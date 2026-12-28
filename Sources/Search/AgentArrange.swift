import SwiftUI

// Arranging your tabs with a coding agent: you ask the one you already run
// to tidy up, it reads your tabs (list_tabs) and sends one plan
// (arrange_tabs): tabs into groups, new names, tabs into Archived Tabs. Lun
// does no thinking of its own. It checks the plan, shows it to you
// (AgentArrangeCard), and carries it out in one step once you say Arrange;
// one ⌘Z, or Undo on the line that says it is done, takes all of it back
// (MovePicked.swift).
//
// Only the tabs of the window and the space the agent works in, and only
// for an agent you let see your open tabs. What you are using stays,
// whatever the plan says: the tab in front, a pin, one playing sound or on a
// call, one holding something typed. Looked at when the plan comes, and
// again the moment you say yes. There is no closing: a tab the archive
// can't keep stays too.
//
// A call waits for you a while, as a step that submits does (AgentAsk). Not
// answered by then, the agent is told to call again; the plan stays up, a
// need of yours (AgentNeeds), and what came of it is kept for its next try.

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
    /// The tabs beside it in Split View.
    var beside: [String] = []
}

/// A plan held against the tabs as they are: what is left to do, and what is
/// left alone with why.
struct AgentPlanSettled: Equatable {
    struct Group: Equatable {
        /// The group already there; nil makes a new one.
        let id: UUID?
        let name: String
        /// The colour it gets; nil leaves it as it is.
        let colour: Int?
        /// The tabs to put in it: none when only its colour changes.
        let tabs: [String]
    }
    struct Left: Equatable {
        let page: String
        let why: String
    }

    var groups: [Group] = []
    var rename: [AgentPlan.Name] = []
    var archive: [String] = []
    var left: [Left] = []

    var isEmpty: Bool { groups.isEmpty && rename.isEmpty && archive.isEmpty }
    /// The tabs it touches.
    var pages: [String] { groups.flatMap(\.tabs) + rename.map(\.page) + archive }

    static let unknown = "no tab of the person's with that handle here"

    private init() {}

    init(_ plan: AgentPlan, tabs facts: [String: AgentTabFacts], groups there: [TabGroup]) {
        groups = plan.groups.map { Group(id: nil, name: $0.name, colour: $0.colour, tabs: $0.tabs) }
        rename = plan.rename
        archive = plan.archive
        self = held(against: facts, groups: there)
    }

    /// What can still be done of it, with the tabs as they are now: never
    /// more than it held, so a yes is only ever to what was shown.
    func held(against facts: [String: AgentTabFacts], groups there: [TabGroup]) -> AgentPlanSettled {
        // Where each goes: a split goes whole, or stays.
        var going: [String: String] = [:]
        for group in groups { for page in group.tabs { going[page] = "group|\(group.name)" } }
        for page in archive { going[page] = "archive" }

        func why(_ page: String) -> String? {
            guard let fact = facts[page] else { return Self.unknown }
            if let stays = fact.stays { return stays }
            guard let place = going[page] else { return nil }
            if place == "archive", let keeps = fact.keeps { return keeps }
            for other in fact.beside {
                if going[other] != place { return "in Split View with \(other), which isn't going with it" }
                if let stays = facts[other]?.stays ?? (place == "archive" ? facts[other]?.keeps : nil) {
                    return "in Split View with \(other), which stays: \(stays)"
                }
            }
            return nil
        }
        var out = AgentPlanSettled(), stay = Set<String>(), seen = Set<String>()
        out.left = left
        for page in groups.flatMap(\.tabs) + rename.map(\.page) + archive where seen.insert(page).inserted {
            guard let why = why(page) else { continue }
            out.left.append(Left(page: page, why: why))
            stay.insert(page)
        }
        for group in groups {
            let old = there.first { group.id == nil ? AgentPlan.same($0.name, group.name) : $0.id == group.id }
            let free = group.tabs.filter { !stay.contains($0) }
            let tabs = free.filter { old == nil || facts[$0]?.group != old?.id }
            let colour = group.colour.flatMap { $0 == (old?.colour ?? 0) ? nil : $0 }
            // One already there may be given a colour alone, by a plan that
            // names a tab it holds.
            guard !tabs.isEmpty || (old != nil && colour != nil && (group.tabs.isEmpty || !free.isEmpty)) else { continue }
            out.groups.append(Group(id: old?.id, name: old?.name ?? group.name, colour: colour, tabs: tabs))
        }
        out.rename = rename.filter { !stay.contains($0.page) && facts[$0.page]?.name != $0.name }
        out.archive = archive.filter { !stay.contains($0) }
        return out
    }

    /// Nothing left of it, before you were asked or once you had said yes:
    /// why, for the agent.
    func refusal(asked: Bool = false) -> AgentRefusal {
        guard !left.isEmpty else {
            return AgentRefusal(code: "nothing_to_arrange", message: "The person's tabs are that way already")
        }
        let some = left.prefix(10).map { "\($0.page): \($0.why)" }.joined(separator: "; ")
        let more = left.count > 10 ? "; and \(left.count - 10) more" : ""
        return AgentRefusal(code: "nothing_to_arrange",
                            message: (asked ? "The person said yes, but by then nothing in the plan could be done. " : "Nothing in the plan can be done now. ")
                                + some + more,
                            hint: "Call list_tabs: left_alone says which tabs stay, and why." + (asked ? "" : " The person wasn't asked."))
    }
}

@MainActor
final class AgentArrange: ObservableObject {
    static let shared = AgentArrange()

    /// How long a call is held for your answer, short of its own timeout.
    static let patience: TimeInterval = 20
    /// The bench's, in a test run.
    var patienceForTest: TimeInterval?
    /// How long pages have to say whether something is typed in them. One
    /// that doesn't answer by then is left alone, as if it held something.
    static let asking: TimeInterval = 1.5
    /// The same for list_tabs, which only tells.
    static let telling: TimeInterval = 0.5

    @MainActor
    final class Question {
        /// The agent asking (AgentSession.id), whose need it is.
        let session: UUID
        let client: String
        weak var browser: Browser?
        /// The space whose tabs it is about: up only while you are in it.
        let space: UUID
        let plan: AgentPlan
        /// The tabs by the agent's own names for them, as when it asked.
        let handles: [String: Tab.ID]
        let work: AgentPlanSettled
        fileprivate var answer: (([String: Any]) -> Void)?
        fileprivate var holds = 0

        fileprivate init(session: AgentSession, browser: Browser, plan: AgentPlan, handles: [String: Tab.ID], work: AgentPlanSettled) {
            (self.session, client, space) = (session.id, session.name, browser.spaceID)
            (self.plan, self.handles, self.work) = (plan, handles, work)
            self.browser = browser
        }

        var waiting: Bool { answer != nil }

        var title: String { "Let \(client.isEmpty ? "the agent" : client) arrange your tabs?" }

        /// In a line, for the notification: Lun's own words, none of the
        /// agent's.
        var short: String {
            func count(_ n: Int, _ one: String, _ many: String) -> String? { n == 0 ? nil : n == 1 ? "1 \(one)" : "\(n) \(many)" }
            let parts = [count(work.groups.count, "group", "groups"), count(work.rename.count, "new name", "new names"),
                         count(work.archive.count, "tab into Archived Tabs", "tabs into Archived Tabs")].compactMap { $0 }
            return parts.joined(separator: ", ")
        }

        /// Told to call again: the answer counts at once all the same.
        static let stopped = "It stopped waiting. Your answer still counts, and it hears it when it tries again."
    }

    /// The plan each agent has put to you: one at a time.
    @Published private(set) var questions: [UUID: Question] = [:]
    /// What came of a plan whose agent had stopped waiting.
    private var kept: [UUID: (plan: AgentPlan, said: [String: Any], at: Date)] = [:]
    /// For this long: the same plan much later is a new one.
    private static let keeping: TimeInterval = 600
    /// The plan being checked for each agent, before you are asked.
    private var checks: [UUID: UUID] = [:]

    private init() {}

    /// A plan for the tabs of the space on screen in `browser`.
    func ask(_ request: [String: Any], _ session: AgentSession, _ browser: Browser, _ answer: @escaping ([String: Any]) -> Void) throws {
        guard session.consent.seesTabs else { throw Self.blind }
        guard !browser.isPrivate, !browser.isPopup else {
            throw AgentRefusal(code: "not_yours", message: "Tabs in a private window are never arranged for the person")
        }
        let plan = try AgentPlan(request), space = browser.spaceID, id = session.id
        guard plan.groups.isEmpty || browser.prefs.usesTabGroups else {
            throw AgentRefusal(code: "bad_request", message: "Tab groups are turned off in this Lun", hint: "Send rename and archive alone.")
        }
        // The same plan again: what came of it, or the same question still,
        // whichever space you have gone to meanwhile.
        if let done = kept.removeValue(forKey: id), done.plan == plan, -done.at.timeIntervalSinceNow < Self.keeping {
            return answer(done.said)
        }
        if let question = questions[id], question.plan == plan { return hold(question, answer) }
        // Another plan takes the place of the one that was up.
        drop(id)
        let check = UUID()
        checks[id] = check
        let handles = session.pages
        look(at: plan.pages, handles, id, browser) { [weak self, weak session, weak browser] facts in
            // Called off, or gone, while the pages were asked.
            guard let self, checks[id] == check else { return }
            checks[id] = nil
            guard let session, let browser, browser.spaceID == space else { return answer(Self.moved.said) }
            let work = AgentPlanSettled(plan, tabs: facts, groups: browser.tabGroups)
            guard !work.isEmpty else { return answer(work.refusal().said) }
            let question = Question(session: session, browser: browser, plan: plan, handles: handles, work: work)
            questions[id] = question
            AgentNeeds.shared.raise(id, client: question.client, .arrange, text: question.short)
            hold(question, answer)
        }
    }

    /// The call waits for you, for a while.
    private func hold(_ question: Question, _ answer: @escaping ([String: Any]) -> Void) {
        objectWillChange.send()
        question.answer = answer
        question.holds += 1
        let turn = question.holds
        DispatchQueue.main.asyncAfter(deadline: .now() + (patienceForTest ?? Self.patience)) { [weak self, weak question] in
            guard let self, let question, questions[question.session] === question, question.holds == turn,
                  let answer = question.answer else { return }
            objectWillChange.send()
            question.answer = nil
            answer(Self.waiting.said)
        }
    }

    /// The question of an agent that works in this window, up while you are
    /// in the space it is about.
    func pending(in browser: Browser) -> Question? {
        guard !questions.isEmpty else { return nil }
        return AgentControl.shared.sessions.lazy.compactMap { self.questions[$0.id] }
            .first { $0.browser === browser && $0.space == browser.spaceID }
    }

    /// Arrange, on the card: carried out at once, whether or not the agent
    /// still waits.
    func allow(_ question: Question) {
        guard take(question), let browser = question.browser else { return }
        look(at: question.work.pages, question.handles, question.session, browser) { [weak self, weak browser] facts in
            guard let self, let browser else { return }
            guard browser.spaceID == question.space else { return tell(question, Self.moved.said) }
            let work = question.work.held(against: facts, groups: browser.tabGroups)
            guard !work.isEmpty else {
                browser.announce("Nothing arranged: those tabs are in use")
                return tell(question, work.refusal(asked: true).said)
            }
            tell(question, browser.arrange(work, handles: question.handles))
        }
    }

    /// Don't, on the card.
    func deny(_ question: Question) {
        guard take(question) else { return }
        tell(question, Self.declined.said)
    }

    private func take(_ question: Question) -> Bool {
        guard questions[question.session] === question else { return false }
        questions[question.session] = nil
        AgentNeeds.shared.resolve(question.session, .arrange)
        return true
    }

    /// The agent hears it now, or at its next try with the same plan.
    private func tell(_ question: Question, _ said: [String: Any]) {
        if let answer = question.answer {
            question.answer = nil
            answer(said)
        } else if AgentControl.shared.sessions.contains(where: { $0.id == question.session }) {
            kept[question.session] = (question.plan, said, Date())
        }
    }

    private func drop(_ session: UUID) {
        checks[session] = nil
        guard let question = questions.removeValue(forKey: session) else { return }
        question.answer = nil
        AgentNeeds.shared.resolve(session, .arrange)
    }

    /// Its client called off what waits for an answer: you aren't asked any
    /// more. One it had stopped waiting for stays up.
    func withdraw(session: UUID) {
        checks[session] = nil
        if questions[session]?.waiting == true { drop(session) }
    }

    /// An agent gone: nobody is left to hear the answer.
    func forget(session: UUID) {
        drop(session)
        kept[session] = nil
    }

    /// The notification clicked: the space it is about, in its window.
    func bring(_ session: UUID) {
        guard let question = questions[session], let browser = question.browser, browser.spaceID != question.space,
              browser.spaces.contains(where: { $0.id == question.space }) else { return }
        browser.switchSpace(to: question.space)
    }

    // MARK: the tabs

    /// What Lun knows of the tabs a plan names, as they are this moment, once
    /// their pages have said whether something is typed in them.
    private func look(at pages: [String], _ handles: [String: Tab.ID], _ session: UUID, _ browser: Browser,
                      _ done: @escaping ([String: AgentTabFacts]) -> Void) {
        let named = Dictionary(pages.compactMap { page in handles[page].map { (page, $0) } }, uniquingKeysWith: { a, _ in a })
        let ids = Set(named.values)
        typed(in: browser.tabs.filter { ids.contains($0.id) }, within: Self.asking) { [weak browser] typed in
            guard let browser else { return done([:]) }
            let tabs = Dictionary((browser.tabs + browser.agentPages).map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
            let pages = Dictionary(handles.map { ($0.value, $0.key) }, uniquingKeysWith: { a, _ in a })
            var facts: [String: AgentTabFacts] = [:]
            for (page, id) in named {
                guard let tab = tabs[id], !tab.shy else { continue }
                facts[page] = AgentTabFacts(stays: self.stays(tab, session, browser, typed: typed), keeps: browser.notArchived(tab),
                                            group: browser.group(of: tab), name: tab.name,
                                            beside: browser.split(for: tab)?.others(than: id).map { pages[$0] ?? "another tab" } ?? [])
            }
            done(facts)
        }
    }

    /// Why a tab is left alone whatever an agent plans; nil when it may go.
    /// `typed`: what the pages said of something typed in them.
    func stays(_ tab: Tab, _ session: UUID, _ browser: Browser, typed: [Tab.ID: String] = [:]) -> String? {
        let agents = AgentControl.shared.sessions
        if agents.contains(where: { $0.id == session && $0.own.contains(tab.id) }) { return "a tab of your own: close_tab closes it" }
        if agents.contains(where: { $0.id != session && ($0.own.contains(tab.id) || $0.yours.contains(tab.id)) }) {
            return "another agent works in it"
        }
        if tab.id == browser.activeID { return "in front" }
        if browser.visibleTabIDs.contains(tab.id) { return "on screen, beside the tab in front" }
        if browser.twinOnScreen(tab) { return "on screen in another window" }
        if tab.pin != nil { return "pinned" }
        if tab.bench { return "opened by a script" }
        if tab.noisy { return "playing sound" }
        if let web = tab.built, web.cameraCaptureState != .none || web.microphoneCaptureState != .none { return "on a call" }
        if tab.onCall { return "on a call" }
        if tab.recording { return "being recorded" }
        return typed[tab.id]
    }

    /// The tabs whose pages hold something typed and not sent, or don't say.
    private func typed(in tabs: [Tab], within: TimeInterval, _ done: @escaping ([Tab.ID: String]) -> Void) {
        var silent = Set(tabs.map(\.id)), held: [Tab.ID: String] = [:], told = false
        func finish() {
            guard !told else { return }
            told = true
            for id in silent { held[id] = "its page isn't answering" }
            done(held)
        }
        guard !tabs.isEmpty else { return finish() }
        for tab in tabs {
            let id = tab.id
            tab.unsaved { typed in
                silent.remove(id)
                if typed { held[id] = "something typed in it isn't sent" }
                if silent.isEmpty { finish() }
            }
        }
        if !told { DispatchQueue.main.asyncAfter(deadline: .now() + within) { finish() } }
    }

    /// What list_tabs adds of each of your tabs, for an agent you let see
    /// them: enough to plan with, and why one would be left alone.
    func places(_ tabs: [Tab], _ session: AgentSession, _ browser: Browser, _ done: @escaping ([Tab.ID: [String: Any]]) -> Void) {
        let yours = tabs.filter { !session.own.contains($0.id) }
        guard session.consent.seesTabs, !yours.isEmpty else { return done([:]) }
        let id = session.id
        typed(in: yours, within: Self.telling) { [weak self, weak browser, weak session] typed in
            guard let self, let browser, let session else { return done([:]) }
            let pages = Dictionary(session.pages.map { ($0.value, $0.key) }, uniquingKeysWith: { a, _ in a })
            let groups = Dictionary(browser.tabGroups.map { ($0.id, $0.name) }, uniquingKeysWith: { a, _ in a })
            done(Dictionary(yours.map { tab -> (Tab.ID, [String: Any]) in
                var out: [String: Any] = [:]
                if let group = browser.group(of: tab).flatMap({ groups[$0] }) { out["group"] = group }
                if tab.pin != nil { out["pinned"] = true }
                if let name = tab.name { out["name"] = name }
                if let others = browser.split(for: tab)?.others(than: tab.id).compactMap({ pages[$0] }), !others.isEmpty { out["split_with"] = others }
                if let why = self.stays(tab, id, browser, typed: typed) { out["left_alone"] = why }
                else if let why = browser.notArchived(tab) { out["not_archived"] = why }
                return (tab.id, out)
            }, uniquingKeysWith: { a, _ in a }))
        }
    }

    // MARK: what the agent is told

    /// Agents let in without a question never see your tabs (AgentTrust): to
    /// change that, Lun has to ask about it again.
    static let blind = AgentRefusal(
        code: "not_yours", message: "The person hasn't let you see their open tabs",
        hint: "Tell them how: Lun asks when you connect, and they tick “Let it see my open tabs” under More… before they press Allow. "
            + "If Lun lets you in without asking, they first press Forget… beside you in Settings › General › Coding agents. "
            + "Then call disconnect, and any tool again.")

    static let waiting = AgentRefusal(
        code: "waiting_for_person", message: "Lun is showing the person your plan; they haven't answered yet, and nothing has moved",
        hint: "Call it again with exactly the same plan to keep waiting, or to hear what they said.")

    static let declined = AgentRefusal(
        code: "declined", message: "The person said no: nothing was moved",
        hint: "Don't send the plan again. Ask the person what they want instead.")

    static let moved = AgentRefusal(
        code: "nothing_to_arrange", message: "The person went to another space first: nothing was moved",
        hint: "Call list_tabs again: it lists the space they are in now.")

    /// For the bench.
    var state: [String: Any] {
        ["questions": questions.values.map { question -> [String: Any] in
            ["client": question.client, "title": question.title, "short": question.short, "waiting": question.waiting,
             "groups": question.work.groups.map(\.name), "rename": question.work.rename.map(\.name),
             "archive": question.work.archive, "left": question.work.left.map(\.page),
             "shown": question.browser.map { pending(in: $0) === question } ?? false]
         }, "kept": kept.count]
    }
}

extension Browser {
    /// Why Archived Tabs can't take a tab, or shouldn't; nil when it can.
    func notArchived(_ tab: Tab) -> String? {
        if let reason = busy(tab) { return reason }
        if !prefs.keepsHistory { return "history is off, so the archive keeps nothing" }
        return archivable(tab) == nil ? "the archive can't keep this page" : nil
    }

    /// A plan you said yes to, in one step that ⌘Z takes back. No tab is
    /// brought to the front, no page wakes and no folded group opens. What
    /// was done, for the agent.
    func arrange(_ work: AgentPlanSettled, handles: [String: Tab.ID]) -> [String: Any] {
        let byID = Dictionary(tabs.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        func named(_ page: String) -> Tab? { handles[page].flatMap { byID[$0] } }
        var archived: [String] = [], left = work.left
        var away: MoveUndo.Away?
        Browser.lastMove = nil
        undoableMove(.arrange) {
            objectWillChange.send()
            var moving: [Tab] = [], emptied = Set<UUID>()
            for group in work.groups {
                let id = group.id ?? UUID()
                if let at = tabGroups.firstIndex(where: { $0.id == id }) {
                    if let colour = group.colour { tabGroups[at].colour = colour == 0 ? nil : colour }
                } else {
                    tabGroups.append(TabGroup(id: id, name: group.name, collapsed: false, colour: group.colour == 0 ? nil : group.colour))
                }
                // A split's pages stay side by side, in their own order.
                for tab in group.tabs.compactMap(named) where !moving.contains(where: { $0 === tab }) {
                    let together = split(for: tab)?.tabs.compactMap { byID[$0] } ?? [tab]
                    for tab in together {
                        if let old = tab.groupID, old != id { emptied.insert(old) }
                        tab.groupID = id
                    }
                    moving += together
                }
            }
            if !moving.isEmpty {
                let ids = Set(moving.map(\.id))
                rearrangeTabs(tabs.filter { !ids.contains($0.id) } + moving)
                arrangeGroupedTabs()
                for id in emptied { removeEmptyGroup(id) }
            }
            for entry in work.rename { named(entry.page)?.name = entry.name }

            // In the archive before it closes, or it doesn't close.
            let before = archive.tabs
            var going: [(page: String, tab: Tab)] = []
            // From the bottom, so the archive lists them as the row did, and
            // ⇧⌘T brings them back in order.
            let row = Dictionary(tabs.enumerated().map { ($0.element.id, $0.offset) }, uniquingKeysWith: { a, _ in a })
            for (page, tab) in work.archive.compactMap({ page in named(page).map { (page, $0) } })
                .sorted(by: { row[$0.1.id] ?? 0 > row[$1.1.id] ?? 0 }) {
                if archive(tab) { going.append((page, tab)) } else { left.append(.init(page: page, why: "the archive couldn't keep it")) }
            }
            guard !going.isEmpty else { return }
            closingTogether(.tabs) { batch in
                for (_, tab) in going {
                    rememberGroupsEmptied(by: tab)
                    close(tab)
                }
                away = MoveUndo.Away(batch: batch, count: ghosts.filter { $0.batch == batch }.count, archive: archive.step(since: before))
            }
            archived = work.archive.filter { page in going.contains { $0.page == page } }
        }
        Browser.lastMove?.away = away
        writeSession(now: true)
        announce(Browser.lastMove == nil ? "Nothing arranged" : "Tabs arranged", undo: Browser.lastMove)
        let made = work.groups.map { group -> [String: Any] in
            let there = tabGroups.first { group.id == nil ? AgentPlan.same($0.name, group.name) : $0.id == group.id }
            let colour = there?.colour ?? 0
            return ["name": group.name, "new": group.id == nil, "colour": AgentPlan.colours.indices.contains(colour) ? AgentPlan.colours[colour] : "none",
                    "tabs": group.tabs]
        }
        return ["arranged": true, "groups": made, "renamed": work.rename.map { ["page": $0.page, "name": $0.name] }, "archived": archived,
                "left": left.map { ["page": $0.page, "why": $0.why] },
                "note": "Done in one step. The person can take all of it back with ⌘Z. Archived tabs are under History › Archived Tabs."]
    }
}
