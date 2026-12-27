import SwiftUI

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

@MainActor
final class AgentAsk: ObservableObject {
    static let shared = AgentAsk()

    private static let key = "agents.askBeforeSubmit"
    /// How long a call is held for your answer, short of its own timeout.
    static let patience: TimeInterval = 20
    /// The bench's, in a test run.
    var patienceForTest: TimeInterval?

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
        fileprivate var resume: (() -> Void)?
        fileprivate var refuse: ((AgentRefusal) -> Void)?

        init(what: String, host: String, client: String, session: UUID, press: String? = nil, form: AgentAskForm? = nil) {
            self.what = what
            self.press = press ?? what
            self.form = form
            self.host = host
            self.client = client
            self.session = session
        }

        var waiting: Bool { resume != nil }

        /// The question on its card (AgentAskCard).
        var title: String {
            let who = client.isEmpty ? "the agent" : client
            return form == nil ? "Let \(who) press \(press)?" : "Let \(who) submit this form?"
        }

        /// On its page's row under its agent, which is named over it.
        var short: String { form == nil ? "Press \(press)?" : "Submit this form?" }

        /// Which button, and where, with it out of sight.
        var place: String { form == nil ? "On \(host)" : "With \(press) on \(host)" }

        /// What it asks, said in full: what it would press, where, and
        /// whether it still waits for the answer.
        var said: String {
            let press = "It would press \(what) on \(host)."
            return waiting ? press : press + " " + Self.stopped
        }

        /// Told to call again: the answer counts once it does.
        static let stopped = "It stopped waiting; your answer is kept for when it tries again."
    }

    @Published private(set) var sites: Set<String>
    @Published private(set) var questions: [Tab.ID: Question] = [:]
    private var granted: Set<String> = []
    private var declined: Set<String> = []

    private init() {
        sites = Set(Store.settings.stringArray(forKey: Self.key) ?? [])
    }

    /// A site as it is asked about: its host, without www.
    static func site(_ url: URL?) -> String? {
        guard let host = url?.host?.lowercased(), !host.isEmpty else { return nil }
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
        if granted.remove(key) != nil { return true }
        if declined.remove(key) != nil {
            refuse(Self.declined(host))
            return false
        }
        // Something else asked in the tab before: that call is told to wait.
        if let old = questions[tab.id], let waiting = old.refuse, old.waiting {
            old.resume = nil
            old.refuse = nil
            waiting(Self.waiting(old.host))
        }
        // Another agent's, in a tab of yours both work in: no longer up, so
        // no longer a need of that one's.
        if let old = questions[tab.id], old.session != session {
            AgentNeeds.shared.resolve(old.session, tab: tab.id, .submit)
        }
        let question = Question(what: what, host: host, client: client, session: session, press: press, form: form)
        question.resume = resume
        question.refuse = refuse
        questions[tab.id] = question
        AgentNeeds.shared.raise(session, client: client, tab: tab.id, .submit, text: "\(what) on \(host)")
        DispatchQueue.main.asyncAfter(deadline: .now() + (patienceForTest ?? Self.patience)) { [weak self, weak question] in
            guard let self, let question, questions[tab.id] === question, let refuse = question.refuse else { return }
            question.resume = nil
            question.refuse = nil
            objectWillChange.send()
            refuse(Self.waiting(host))
        }
        return false
    }

    /// Submit, in the bar or on the row.
    func allow(_ tab: Tab) {
        guard let question = questions.removeValue(forKey: tab.id) else { return }
        AgentMarks.shared.release(tab.id)
        AgentNeeds.shared.resolve(question.session, tab: tab.id, .submit)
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
            AgentMarks.shared.release(id)
            AgentNeeds.shared.resolve(session, tab: id, .submit)
        }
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
            AgentMarks.shared.release(id)
            AgentNeeds.shared.resolve(session, tab: id, .submit)
        }
    }

    /// Its agent gone: nothing left asked in its tabs.
    func forget(_ tabs: Set<Tab.ID>) {
        for id in tabs {
            if let question = questions.removeValue(forKey: id) { AgentNeeds.shared.resolve(question.session, tab: id, .submit) }
        }
        granted = granted.filter { key in !tabs.contains { key.hasPrefix("\($0)|") } }
        declined = declined.filter { key in !tabs.contains { key.hasPrefix("\($0)|") } }
    }

    static func waiting(_ host: String) -> AgentRefusal {
        AgentRefusal(code: "waiting_for_person",
                     message: "Lun is asking the person before this submits on \(host); they haven't answered yet",
                     hint: "Call it again, the same way, to keep waiting: once they say Submit, it goes through.")
    }

    static func declined(_ host: String) -> AgentRefusal {
        AgentRefusal(code: "declined", message: "The person said no to submitting this on \(host)",
                     hint: "Don't submit it. Ask the person what they want instead.")
    }

    /// For the bench.
    var state: [String: Any] {
        ["sites": sites.sorted(),
         "questions": questions.map { ["tab": String($0.key.uuidString.prefix(8)).lowercased(), "what": $0.value.what, "client": $0.value.client,
                                        "waiting": $0.value.waiting] }]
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
