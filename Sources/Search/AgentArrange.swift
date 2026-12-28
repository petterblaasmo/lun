import Combine
import SwiftUI

// Arranging your tabs with a coding agent: you ask the one you already run
// to tidy up, it reads your tabs (list_tabs) and sends one plan
// (arrange_tabs): tabs into groups, new names, tabs into the Archive. Lun
// does no thinking of its own. It checks the plan, shows it to you
// (AgentArrangeCard), and carries it out in one step once you say Arrange;
// one ⌘Z, or Undo on the line that says it is done, takes all of it back
// (PlanUndo).
//
// Only the tabs of the window and the space the agent works in, and only
// for an agent you let see your open tabs. What you are using stays,
// whatever the plan says: the tab in front, a pin, one playing sound or on a
// call, one with something filled in (AgentDrafts). There is no closing: a
// tab the archive can't keep stays too.
//
// The plan is held against the tabs (AgentPlanSettled) when it comes, each
// time they change while the card is up, and the moment you say yes: the card
// always shows what a yes would do, and a yes never does more than it shows.
// With nothing left of the plan the card goes by itself.
//
// A call waits for you a while, as a step that submits does (AgentAsk). Not
// answered by then, the agent is told to call again; the plan stays up, a
// need of yours (AgentNeeds), and what came of it is kept for its next try.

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
        /// What a yes does now.
        fileprivate(set) var work: AgentPlanSettled
        fileprivate var answer: (([String: Any]) -> Void)?
        fileprivate var holds = 0

        /// Every tab the card has shown something to be done with: one that
        /// stays after all says so.
        private var shown: Set<String>
        /// Your groups the plan's names stand for, so one you give another
        /// name meanwhile is still that one.
        fileprivate private(set) var known: [String: UUID]
        /// What the pages said of something filled in, and the tabs on
        /// screen as they were asked: you may write in one while it is.
        fileprivate var typed: [Tab.ID: String]
        fileprivate var seen: Set<Tab.ID>
        fileprivate var watch: AnyCancellable?
        /// A change waits for the turn to end; the pages are being asked.
        fileprivate var due = false, asking = false

        fileprivate init(session: AgentSession, browser: Browser, plan: AgentPlan, handles: [String: Tab.ID],
                         typed: [Tab.ID: String], known: [String: UUID], work: AgentPlanSettled) {
            (self.session, client, space) = (session.id, session.name, browser.spaceID)
            (self.plan, self.handles, self.typed, self.known, self.work) = (plan, handles, typed, known, work)
            (seen, shown) = (browser.visibleTabIDs, Set(work.pages))
            self.browser = browser
        }

        /// The tabs have changed, and with them what a yes does.
        fileprivate func settle(_ now: AgentPlanSettled) {
            work = now
            shown.formUnion(now.pages)
            for group in now.groups { if let id = group.id { known[group.asked] = id } }
        }

        /// Those of `pages` the card has shown and that stay after all.
        func stayed(_ pages: [String]) -> [AgentPlanSettled.Left] {
            work.left.filter { shown.contains($0.page) && pages.contains($0.page) }
        }

        var waiting: Bool { answer != nil }

        var title: String { "Let \(client.isEmpty ? "the agent" : client) arrange your tabs?" }

        /// In a line, for the notification: Lun's own words, none of the
        /// agent's.
        var short: String {
            func count(_ n: Int, _ one: String, _ many: String) -> String? { n == 0 ? nil : n == 1 ? "1 \(one)" : "\(n) \(many)" }
            let parts = [count(work.groups.count, "group", "groups"), count(work.rename.count, "new name", "new names"),
                         count(work.archive.count, "tab into the Archive", "tabs into the Archive")].compactMap { $0 }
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
        if let question = questions[id], question.plan == plan, question.browser != nil { return hold(question, answer) }
        // Another plan takes the place of the one that was up.
        drop(id)
        let check = UUID()
        checks[id] = check
        let handles = session.pages
        look(at: plan.pages, handles, browser) { [weak self, weak session, weak browser] typed in
            // Called off, or gone, while the pages were asked.
            guard let self, checks[id] == check else { return }
            checks[id] = nil
            guard let session, let browser, browser.spaceID == space else { return answer(Self.moved.said) }
            let known = Dictionary(plan.groups.compactMap { group in
                browser.tabGroups.first { AgentPlan.same($0.name, group.name) }.map { (group.name, $0.id) }
            }, uniquingKeysWith: { a, _ in a })
            let work = AgentPlanSettled(plan, in: scene(plan.pages, handles, id, browser, typed: typed), known: known)
            guard !work.isEmpty else { return answer(work.refusal().said) }
            let question = Question(session: session, browser: browser, plan: plan, handles: handles, typed: typed, known: known, work: work)
            questions[id] = question
            watch(question, browser)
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

    /// The card follows the tabs while it is up: their row, their groups and
    /// each tab the plan names. Once per turn, however much changed in it.
    private func watch(_ question: Question, _ browser: Browser) {
        let ids = Set(question.plan.pages.compactMap { question.handles[$0] })
        let changes = [browser.objectWillChange.map { _ in }.eraseToAnyPublisher()]
            + browser.tabs.filter { ids.contains($0.id) }.map { $0.objectWillChange.map { _ in }.eraseToAnyPublisher() }
        question.watch = Publishers.MergeMany(changes).sink { [weak self, weak question] in
            guard let question, !question.due else { return }
            question.due = true
            DispatchQueue.main.async {
                question.due = false
                self?.follow(question)
            }
        }
    }

    private func follow(_ question: Question) {
        guard questions[question.session] === question, !question.asking, let browser = question.browser else { return }
        guard browser.spaces.contains(where: { $0.id == question.space }) else {
            if take(question) { tell(question, Self.moved.said) }
            return
        }
        // Up again when you are back in its space, and looked at then.
        guard browser.spaceID == question.space else { return }
        guard browser.visibleTabIDs != question.seen else { return settle(question, browser) }
        // You have been in a tab: its page is asked again first.
        question.seen = browser.visibleTabIDs
        question.asking = true
        look(at: question.plan.pages, question.handles, browser) { [weak self, weak question] typed in
            guard let question else { return }
            (question.typed, question.asking) = (typed, false)
            self?.follow(question)
        }
    }

    private func settle(_ question: Question, _ browser: Browser) {
        let plan = question.plan
        let now = AgentPlanSettled(plan, in: scene(plan.pages, question.handles, question.session, browser, typed: question.typed), known: question.known)
        guard now != question.work else { return }
        guard now.isEmpty else {
            objectWillChange.send()
            return question.settle(now)
        }
        // You have done all of it yourself, or are using what is left.
        if take(question) { tell(question, now.refusal(.shown).said) }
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
        let pages = question.work.pages
        look(at: pages, question.handles, browser) { [weak self, weak browser] typed in
            guard let self, let browser else { return }
            guard browser.spaceID == question.space else { return tell(question, Self.moved.said) }
            let work = question.work.held(in: scene(pages, question.handles, question.session, browser, typed: typed))
            guard !work.isEmpty else {
                browser.announce(work.nothing)
                return tell(question, work.refusal(.answered).said)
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
        question.watch = nil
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
        (question.answer, question.watch) = (nil, nil)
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

    /// What the pages of the tabs a plan names say of something filled in.
    private func look(at pages: [String], _ handles: [String: Tab.ID], _ browser: Browser, _ done: @escaping ([Tab.ID: String]) -> Void) {
        let ids = Set(pages.compactMap { handles[$0] })
        typed(in: browser.tabs.filter { ids.contains($0.id) }, within: Self.asking, done)
    }

    /// The tabs a plan names, and those side by side with them, as they are
    /// this moment.
    private func scene(_ pages: [String], _ handles: [String: Tab.ID], _ session: UUID, _ browser: Browser, typed: [Tab.ID: String]) -> AgentTabScene {
        let tabs = Dictionary((browser.tabs + browser.agentPages).map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        let names = Dictionary(handles.map { ($0.value, $0.key) }, uniquingKeysWith: { a, _ in a })
        func called(_ id: Tab.ID) -> String { names[id] ?? id.uuidString }
        var scene = AgentTabScene()
        for page in pages {
            guard scene.tabs[page] == nil, let tab = handles[page].flatMap({ tabs[$0] }), !tab.shy else { continue }
            scene.tabs[page] = AgentTabFacts(stays: stays(tab, session, browser, typed: typed), keeps: browser.notArchived(tab),
                                             group: browser.group(of: tab), name: tab.name, split: browser.split(for: tab)?.tabs.map(called) ?? [])
        }
        scene.groups = browser.tabGroups
        for group in browser.tabGroups { scene.rows[group.id] = browser.tabs(in: group.id).map { called($0.id) } }
        return scene
    }

    /// Why a tab is left alone whatever an agent plans; nil when it may go.
    /// `typed`: what the pages said of something filled in.
    func stays(_ tab: Tab, _ session: UUID, _ browser: Browser, typed: [Tab.ID: String] = [:]) -> String? {
        let agents = AgentControl.shared.sessions
        if agents.contains(where: { $0.id == session && $0.own.contains(tab.id) }) { return "a tab of your own: close_tab closes it" }
        if agents.contains(where: { $0.id != session && ($0.own.contains(tab.id) || $0.yours.contains(tab.id)) }) {
            return "another agent works in it"
        }
        if tab.id == browser.activeID { return AgentTabFacts.front }
        if browser.visibleTabIDs.contains(tab.id) { return "on screen, beside the tab in front" }
        if browser.twinOnScreen(tab) { return "on screen in another window" }
        if tab.pin != nil { return AgentTabFacts.pinned }
        if tab.bench { return "opened by a script" }
        if tab.noisy { return "playing sound" }
        if let web = tab.built, web.cameraCaptureState != .none || web.microphoneCaptureState != .none { return "on a call" }
        if tab.onCall { return "on a call" }
        if tab.recording { return "being recorded" }
        return typed[tab.id]
    }

    /// The tabs whose pages hold something filled in that would be lost with
    /// them, or don't say.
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
            var drafts: Bool?, found: AgentDrafts.Found?
            func hear() {
                guard let found, let drafts else { return }
                silent.remove(id)
                if AgentDrafts.held(drafts: drafts, found) { held[id] = "something in it is filled in" }
                if silent.isEmpty { finish() }
            }
            tab.unsaved { drafts = $0; hear() }
            AgentDrafts.look(in: tab.built) { found = $0; hear() }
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
             "what": question.work.groups.map(AgentArrangeCard.what), "tabs": question.work.groups.map(\.order),
             "goes": question.browser?.groupsEmptied(by: question.work, handles: question.handles).map(\.name) ?? [],
             "archive": question.work.archive, "left": question.work.left.map(\.page),
             "shown": question.browser.map { pending(in: $0) === question } ?? false]
         }, "kept": kept.count]
    }
}

extension Browser {
    /// Why the Archive can't take a tab, or shouldn't; nil when it can.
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
        let before = PlanUndo.Row(self), stored = archive.tabs
        var archived: [String] = [], left = work.left
        objectWillChange.send()

        var moving: [Tab] = [], emptied = Set<UUID>()
        for group in work.groups {
            let id = group.id ?? UUID()
            if let at = tabGroups.firstIndex(where: { $0.id == id }) {
                if let colour = group.colour { tabGroups[at].colour = colour == 0 ? nil : colour }
            } else {
                tabGroups.append(TabGroup(id: id, name: group.name, collapsed: false, colour: group.colour == 0 ? nil : group.colour))
            }
            for tab in group.order.compactMap(named) {
                if let old = tab.groupID, old != id { emptied.insert(old) }
                tab.groupID = id
                moving.append(tab)
            }
        }
        if !moving.isEmpty {
            let ids = Set(moving.map(\.id))
            rearrangeTabs(tabs.filter { !ids.contains($0.id) } + moving)
            arrangeGroupedTabs()
            for id in emptied { removeEmptyGroup(id) }
        }
        for entry in work.rename { named(entry.page)?.name = entry.name }

        // In the archive before it closes, or it doesn't close. From the
        // bottom, so the archive lists them as the row did, and ⇧⌘T brings
        // them back in order.
        var going: [(page: String, tab: Tab)] = []
        let row = Dictionary(tabs.enumerated().map { ($0.element.id, $0.offset) }, uniquingKeysWith: { a, _ in a })
        for (page, tab) in work.archive.compactMap({ page in named(page).map { (page, $0) } })
            .sorted(by: { row[$0.1.id] ?? 0 > row[$1.1.id] ?? 0 }) {
            if archive(tab, by: .lun) { going.append((page, tab)) } else { left.append(.init(page: page, why: "the archive couldn't keep it")) }
        }
        var batch: UUID?, away: [Ghost] = []
        if !going.isEmpty {
            closingTogether(.tabs) { act in
                for (_, tab) in going {
                    rememberGroupsEmptied(by: tab)
                    // In the archive already, as closed by Lun.
                    close(tab, by: nil)
                }
                (batch, away) = (act, ghosts.filter { $0.batch == act })
            }
            archived = work.archive.filter { page in going.contains { $0.page == page } }
        }

        let plan = PlanUndo(space: spaceID, before: before, after: PlanUndo.Row(self), batch: batch, away: away,
                            archive: going.isEmpty ? nil : archive.step(since: stored))
        keepPlan(plan)
        writeSession(now: true)
        announce("Tabs arranged", plan: plan.id)
        let made = work.groups.map { group -> [String: Any] in
            let there = tabGroups.first { group.id == nil ? AgentPlan.same($0.name, group.name) : $0.id == group.id }
            let colour = there?.colour ?? 0
            return ["name": group.name, "new": group.id == nil, "new_order": group.reordered,
                    "colour": AgentPlan.colours.indices.contains(colour) ? AgentPlan.colours[colour] : "none", "tabs": group.order]
        }
        return ["arranged": true, "groups": made, "renamed": work.rename.map { ["page": $0.page, "name": $0.name] }, "archived": archived,
                "left": left.map { ["page": $0.page, "why": $0.why] },
                "note": "Done in one step. The person can take all of it back with ⌘Z. Archived tabs are under History › Archive."]
    }
}
