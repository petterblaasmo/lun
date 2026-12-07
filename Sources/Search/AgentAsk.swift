import Foundation

// Ask before submitting, for the sites you choose: on such a site, before a
// coding agent sends a form (a submit button, a Save, Send or Pay, a field
// typed with submit, or Enter pressed), Lun asks you, naming what it is
// about to press, and it goes on only once you say Submit: in the bar over
// its page as you watch it (AgentWatchBar), or on the page's row under its
// card. Turned on or off for a site from the site's card; kept between
// launches, in Lun's own settings, never as a row of its own in Settings.
//
// A call waits for you a while. Not answered by then, the agent is told
// you're being asked and to call again; the question stays up, a need of
// yours until it is answered (AgentNeeds), and your answer is kept for that
// call.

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
        fileprivate var resume: (() -> Void)?
        fileprivate var refuse: ((AgentRefusal) -> Void)?

        init(what: String, host: String, client: String, session: UUID) {
            self.what = what
            self.host = host
            self.client = client
            self.session = session
        }

        var waiting: Bool { resume != nil }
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

    /// Whether a step in a tab may go on now. If not, it is put to you:
    /// `resume` runs once you say Submit while it waits, `refuse` answers it
    /// if you say no, or once it has waited long enough.
    func clear(_ tab: Tab, client: String, session: UUID, what: String, submits: Bool,
               resume: @escaping () -> Void, refuse: @escaping (AgentRefusal) -> Void) -> Bool {
        guard submits, let host = Self.site(tab.address), sites.contains(host) else { return true }
        let key = "\(tab.id)|\(what)"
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
        let question = Question(what: what, host: host, client: client, session: session)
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
        granted.insert("\(tab.id)|\(question.what)")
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
            declined.insert("\(tab.id)|\(question.what)")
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
         "questions": questions.map { ["tab": String($0.key.uuidString.prefix(8)).lowercased(), "what": $0.value.what,
                                        "waiting": $0.value.waiting] }]
    }
}
