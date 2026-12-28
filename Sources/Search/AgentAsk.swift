import SwiftUI
import WebKit

// Ask before submitting, for the sites you choose: on such a site, before a
// coding agent sends a form (a submit button, a Save, Send or Pay, a field
// typed with submit, or Enter pressed), Lun asks you, naming what it is
// about to press, and it goes on only once you say Submit: in the bar over
// its page as you watch it (AgentWatchBar), on a card beside the button in a
// tab of yours in front, with what the form would send (AgentAskCard), or on
// the page's row under its card. Wherever its notification takes you,
// the question is there to answer. Turned on or off for a site from the
// site's card; kept between launches, in Lun's own settings, never as a row
// of its own in Settings.
//
// A call waits for you a while. Not answered by then, the agent is told
// you're being asked and to call again; the question stays up, a need of
// yours until it is answered (AgentNeeds), says that the agent stopped
// waiting, and your answer is kept for its next try.
//
// A form can leave a page of the agent's without any of those: a link or a
// list whose script sends it, a script of the agent's own, a timer. That one
// is held as it leaves, in the browser's own answer to WebKit
// (Browser.decide), and nothing of it is sent before you say Submit.

@MainActor
final class AgentAsk: ObservableObject {
    static let shared = AgentAsk()

    private static let key = "agents.askBeforeSubmit"
    /// How long a call is held for your answer, short of its own timeout.
    static let patience: TimeInterval = 20
    /// The bench's, in a test run.
    var patienceForTest: TimeInterval?
    private var patience: TimeInterval { patienceForTest ?? Self.patience }

    final class Question {
        let what: String
        let host: String
        let client: String
        /// The agent asking (AgentSession.id), whose need it is.
        let session: UUID
        /// The button by its name alone, or Enter.
        let press: String
        /// What the form would send, as the page has it now; nil with none.
        fileprivate(set) var form: AgentAskForm?
        /// The form itself, held as it leaves its page; nil for a step asked
        /// about before it is taken.
        fileprivate let leaving: Leaving?
        /// Where it goes, when that is another site.
        fileprivate let to: String?
        /// Your answer to it: none while it waits, nor ever if its page went
        /// somewhere else first.
        fileprivate(set) var answered: Bool?
        fileprivate let asked = Date()
        fileprivate var resume: (() -> Void)?
        fileprivate var refuse: ((AgentRefusal) -> Void)?

        init(what: String, host: String, client: String, session: UUID, press: String? = nil, form: AgentAskForm? = nil,
             leaving: Leaving? = nil, to: String? = nil) {
            self.what = what
            self.press = press ?? what
            self.form = form
            self.leaving = leaving
            self.to = to
            self.host = host
            self.client = client
            self.session = session
        }

        /// A form held as it leaves goes the moment you say so, whether or
        /// not the agent still listens.
        var waiting: Bool { resume != nil || leaving != nil }

        /// The question on its card (AgentAskCard).
        var title: String {
            let who = client.isEmpty ? "the agent" : client
            if form != nil { return "Let \(who) submit this form?" }
            return leaving != nil ? "Let \(who) submit a form?" : "Let \(who) press \(press)?"
        }

        /// On its page's row under its agent, which is named over it.
        var short: String { form != nil ? "Submit this form?" : leaving != nil ? "Submit a form?" : "Press \(press)?" }

        /// Which button, and where, with it out of sight.
        var place: String {
            if leaving != nil { return to.map { "On \(host), to \($0)" } ?? "On \(host)" }
            return form == nil ? "On \(host)" : "With \(press) on \(host)"
        }

        /// What it asks, said in full: what it would press, where, and
        /// whether it still waits for the answer.
        var said: String {
            if leaving != nil { return "It would send \(what) on \(host)" + (to.map { ", to \($0)." } ?? ".") }
            let press = "It would press \(what) on \(host)."
            return waiting ? press : press + " " + Self.stopped
        }

        /// Told to call again: the answer counts once it does.
        static let stopped = "It stopped waiting; your answer is kept for when it tries again."
    }

    /// A form held as it leaves its page: what WebKit waits to be told,
    /// once. Let go of unanswered, it is a no, so no way out of here leaves
    /// WebKit without its answer or sends a form nobody agreed to.
    final class Leaving {
        private var answer: ((Bool) -> Void)?
        init(_ answer: @escaping (Bool) -> Void) { self.answer = answer }
        func settle(_ goes: Bool) {
            let waiting = answer
            answer = nil
            waiting?(goes)
        }
        deinit { answer?(false) }
    }

    /// A yes to a step, which the form that step sends goes by: one form, of
    /// that agent's, in that tab, before its next step and soon.
    struct Pass: Equatable {
        let session: UUID
        let until: Date
        static let lasts: TimeInterval = 30

        func covers(_ session: UUID, at now: Date) -> Bool { self.session == session && now < until }
    }

    @Published private(set) var sites: Set<String>
    @Published private(set) var questions: [Tab.ID: Question] = [:]
    private var granted: Set<String> = []
    private var declined: Set<String> = []
    private var passes: [Tab.ID: Pass] = [:]

    private init() {
        sites = Set(Store.settings.stringArray(forKey: Self.key) ?? [])
    }

    /// A site as it is asked about: its host, without www.
    static func site(_ url: URL?) -> String? { site(host: url?.host) }

    static func site(host: String?) -> String? {
        guard let host = host?.lowercased(), !host.isEmpty else { return nil }
        return host.hasPrefix("www.") ? String(host.dropFirst(4)) : host
    }

    func asks(_ url: URL?) -> Bool { Self.site(url).map(sites.contains) ?? false }

    func set(_ on: Bool, for site: String) {
        if on { sites.insert(site) } else { sites.remove(site) }
        Store.settings.set(sites.sorted(), forKey: Self.key)
    }

    func question(for tab: Tab) -> Question? { questions[tab.id] }

    /// What the form would send now: you may fill in what it left empty
    /// while it asks.
    func tell(_ tab: Tab, form: AgentAskForm?) {
        guard let question = questions[tab.id], question.form != form else { return }
        objectWillChange.send()
        question.form = form
    }

    /// A step held in a tab of yours in front in `browser`, to ask about at
    /// its foot: none while its stage shows an agent's page, whose bar asks,
    /// nor one asked beside its button on the page.
    func pending(in browser: Browser) -> (Tab, Question)? {
        guard AgentLab.shared.shownIn != ObjectIdentifier(browser) else { return nil }
        let shown = browser.visibleTabIDs
        for tab in browser.tabs where shown.contains(tab.id) {
            if let question = questions[tab.id], !AgentMarks.shared.holds(tab.id) { return (tab, question) }
        }
        return nil
    }

    /// Whether a step in a tab may go on now. If not, it is put to you:
    /// `resume` runs once you say Submit while it waits, `refuse` answers it
    /// if you say no, or once it has waited long enough.
    func clear(_ tab: Tab, client: String, session: UUID, what: String, submits: Bool,
               press: String? = nil, form: AgentAskForm? = nil,
               resume: @escaping () -> Void, refuse: @escaping (AgentRefusal) -> Void) -> Bool {
        guard submits, let host = Self.site(tab.address), sites.contains(host) else { return true }
        let key = Self.key(tab.id, session, what)
        if granted.remove(key) != nil {
            passes[tab.id] = Pass(session: session, until: Date().addingTimeInterval(Pass.lasts))
            return true
        }
        if declined.remove(key) != nil {
            refuse(Self.declined(host))
            return false
        }
        replace(in: tab, by: session)
        let question = Question(what: what, host: host, client: client, session: session, press: press, form: form)
        question.resume = resume
        question.refuse = refuse
        questions[tab.id] = question
        AgentNeeds.shared.raise(session, client: client, tab: tab.id, .submit, text: "\(what) on \(host)")
        DispatchQueue.main.asyncAfter(deadline: .now() + patience) { [weak self, weak question] in
            guard let self, let question, questions[tab.id] === question, let refuse = question.refuse else { return }
            question.resume = nil
            question.refuse = nil
            objectWillChange.send()
            refuse(Self.waiting(host))
        }
        return false
    }

    /// Something else asked in the tab before: that call is told to wait, and
    /// a form held there never goes.
    private func replace(in tab: Tab, by session: UUID) {
        guard let old = questions[tab.id] else { return }
        if let waiting = old.refuse, old.waiting {
            old.resume = nil
            old.refuse = nil
            waiting(Self.waiting(old.host))
        }
        old.leaving?.settle(false)
        // Another agent's, in a tab of yours both work in: no longer up, so
        // no longer a need of that one's.
        if old.session != session { AgentNeeds.shared.resolve(old.session, tab: tab.id, .submit) }
    }

    /// Whether a navigation out of an agent's page is a form that waits for
    /// you: one sent, or sent again by going back to a page a form led to, on
    /// a site you `chose`. Not where a form already let through is sent on to
    /// (`redirect`), and none of your own while you have the page (`yours`).
    /// One you said yes to as the step that sends it goes by its Pass.
    static func holds(_ type: WKNavigationType, redirect: Bool, chose: Bool, yours: Bool) -> Bool {
        (type == .formSubmitted || type == .formResubmitted) && !redirect && chose && !yours
    }

    /// The yes kept for the form a step sends, used up.
    func pass(_ tab: Tab, _ session: UUID) -> Bool {
        passes.removeValue(forKey: tab.id)?.covers(session, at: Date()) ?? false
    }

    /// The agent's next step: a yes is for the one before it.
    func stepped(_ session: UUID) { passes = passes.filter { $0.value.session != session } }

    /// A form on its way out of an agent's page, held until you answer:
    /// `answer` is called once, whatever becomes of the page, the agent or
    /// the question, and with no unless you said Submit.
    @discardableResult
    func hold(_ tab: Tab, client: String, session: UUID, host: String, to: String?, answer: @escaping (Bool) -> Void) -> Question {
        replace(in: tab, by: session)
        AgentMarks.shared.release(tab.id)
        let question = Question(what: "a form", host: host, client: client, session: session, leaving: Leaving(answer), to: to)
        questions[tab.id] = question
        AgentNeeds.shared.raise(session, client: client, tab: tab.id, .submit, text: "\(question.what) on \(host)")
        return question
    }

    /// Whether a call still waits for the answer to a form held.
    func waits(for form: Question) -> Bool { Date().timeIntervalSince(form.asked) < patience }

    /// The form held in a tab, if one is.
    func held(_ tab: Tab.ID) -> Question? { questions[tab].flatMap { $0.leaving == nil ? nil : $0 } }

    /// Its page went somewhere else first, or closed: a form held there never
    /// goes, and there is nothing left to ask.
    func dropForm(in tab: Tab.ID) {
        guard let question = held(tab) else { return }
        questions[tab] = nil
        question.leaving?.settle(false)
        AgentNeeds.shared.resolve(question.session, tab: tab, .submit)
    }

    /// Submit, in the bar or on the row.
    func allow(_ tab: Tab) {
        guard let question = questions.removeValue(forKey: tab.id) else { return }
        AgentMarks.shared.release(tab.id)
        AgentNeeds.shared.resolve(question.session, tab: tab.id, .submit)
        question.answered = true
        if let leaving = question.leaving { return leaving.settle(true) }
        granted.insert(Self.key(tab.id, question.session, question.what))
        let resume = question.resume
        question.resume = nil
        question.refuse = nil
        resume?()
    }

    /// Don't, in the bar or on the row.
    func deny(_ tab: Tab) {
        guard let question = questions.removeValue(forKey: tab.id) else { return }
        AgentMarks.shared.release(tab.id)
        AgentNeeds.shared.resolve(question.session, tab: tab.id, .submit)
        question.answered = false
        if let leaving = question.leaving { return leaving.settle(false) }
        if let refuse = question.refuse {
            question.resume = nil
            question.refuse = nil
            refuse(Self.declined(question.host))
        } else {
            declined.insert(Self.key(tab.id, question.session, question.what))
        }
    }

    /// What an answer kept for the next try is for: that step, in that tab,
    /// by the agent you answered. Two agents may work in one dev tab of
    /// yours, and a yes to one never lets the other's same step through.
    private static func key(_ tab: Tab.ID, _ session: UUID, _ what: String) -> String { "\(tab)|\(session)|\(what)" }

    /// An agent gone: what it asked in a tab of yours goes too, as nobody is
    /// left to hear the answer.
    func forget(session: UUID) {
        for (id, question) in questions where question.session == session {
            questions[id] = nil
            question.leaving?.settle(false)
            AgentMarks.shared.release(id)
            AgentNeeds.shared.resolve(session, tab: id, .submit)
        }
        stepped(session)
        granted = granted.filter { !$0.contains("|\(session)|") }
        declined = declined.filter { !$0.contains("|\(session)|") }
    }

    /// Its client called off what waits for an answer: nobody is asked any
    /// more, and an answer given just after never lets the next try through.
    func withdraw(session: UUID) {
        for (id, question) in questions where question.session == session && question.waiting {
            question.resume = nil
            question.refuse = nil
            questions[id] = nil
            question.leaving?.settle(false)
            AgentMarks.shared.release(id)
            AgentNeeds.shared.resolve(session, tab: id, .submit)
        }
    }

    /// Its agent gone: nothing left asked in its tabs.
    func forget(_ tabs: Set<Tab.ID>) {
        for id in tabs {
            passes[id] = nil
            guard let question = questions.removeValue(forKey: id) else { continue }
            question.leaving?.settle(false)
            AgentNeeds.shared.resolve(question.session, tab: id, .submit)
        }
        granted = granted.filter { key in !tabs.contains { key.hasPrefix("\($0)|") } }
        declined = declined.filter { key in !tabs.contains { key.hasPrefix("\($0)|") } }
    }

    static func waiting(_ host: String) -> AgentRefusal {
        AgentRefusal(code: "waiting_for_person",
                     message: "Lun is asking the person before this submits on \(host); they haven't answered yet",
                     hint: "Call it again, the same way, to keep waiting: once they say Submit, it goes through.")
    }

    /// The same, of a form already on its way: pressed again, it would only
    /// be asked about afresh.
    static func waitingToSend(_ host: String) -> AgentRefusal {
        AgentRefusal(code: "waiting_for_person",
                     message: "Lun is asking the person before a form is sent on \(host); they haven't answered yet",
                     hint: "Don't do it again: the form goes on its way once they say Submit. Look at the page in a while.")
    }

    static func declined(_ host: String) -> AgentRefusal {
        AgentRefusal(code: "declined", message: "The person said no to submitting this on \(host)",
                     hint: "Don't submit it. Ask the person what they want instead.")
    }

    /// For the bench.
    var state: [String: Any] {
        ["sites": sites.sorted(),
         "questions": questions.map { id, question -> [String: Any] in
             let fields: [[String]] = question.form?.fields.map { [$0.label, $0.value.said] } ?? []
             return ["tab": String(id.uuidString.prefix(8)).lowercased(), "what": question.what, "client": question.client,
                     "waiting": question.waiting, "said": question.said, "fields": fields]
         }]
    }
}

/// Settings › Privacy › Show Sites…: the sites where a coding agent asks
/// before it submits, each with a way to stop it, as the sites allowed
/// pop-ups are listed there. Turned on from a site's card, where there was
/// no list of them to look over. Nothing shows while there are none.
struct AgentAskSiteList: View {
    @ObservedObject private var ask = AgentAsk.shared

    var body: some View {
        ForEach(ask.sites.sorted(), id: \.self) { site in
            Rule()
            Line(site, "Agents ask before submitting") {
                Pill("Remove") { ask.set(false, for: site) }
                    .accessibilityLabel("Remove: agents ask before submitting on \(site)")
            }
        }
    }
}

/// A step held in a tab of yours, in front in this window, whose button is
/// out of sight or isn't one (Enter): asked at the foot of the window, as the
/// agent's first question is (AgentQuestion). Beside its button otherwise
/// (AgentAskLayer). A page of the agent's own asks in the bar over it as you
/// watch it (AgentWatchBar).
struct AgentSubmitQuestion: View {
    @ObservedObject var browser: Browser
    @ObservedObject private var asks = AgentAsk.shared
    @ObservedObject private var marks = AgentMarks.shared
    @ObservedObject private var lab = AgentLab.shared

    var body: some View {
        Group {
            if let (tab, question) = asks.pending(in: browser) {
                AgentAskCard(tab: tab, question: question)
                    .environment(\.spaceTint, browser.washSpace.tint)
                    .padding(.horizontal, 16)
                    .transition(.bar(.bottom))
            }
        }
        .animation(Motion.settle, value: asks.pending(in: browser)?.0.id)
    }
}
