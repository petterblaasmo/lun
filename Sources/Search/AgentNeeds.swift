import AppKit

// When an agent needs you, one way to say so (#1171): its question waiting
// for Allow, a page it asks you to take over (show_tab with ask or
// take_over: a sign-in, a CAPTCHA), a step it holds until you say
// Submit (AgentAsk), or its plan for your tabs (AgentArrange). Each is a need, kept here until it is resolved: the
// question answered, the page handed back or hidden, the step or the plan
// answered, the tab closed or the agent gone.
//
// While one is open, Lun's Dock icon counts them, and, if you aren't
// looking at the window it waits in, a Mac notification says it: one per
// need, replaced rather than stacked when the same need is said again, and
// taken back the moment it is resolved. Silent, always: no sound, no
// bounce, no window ordered in, Lun never made active, and never macOS's
// question whether Lun may notify: where it hasn't asked, quietly to
// Notification Center (SiteNotifications.mayNotify), and as you set Lun's
// notifications in System Settings after that. Clicking it is your act,
// and brings that window forward on what needs you: the tab, the page in
// its stage, or the question at its foot (SiteNotifications).
//
// Done says nothing: the agent's chat already does.
//
// A test run touches neither the Dock nor Notification Center: it keeps the
// count, and what it would have posted and taken back (SiteNotifications).

struct AgentNeed: Equatable, Identifiable {
    enum Kind: String {
        /// Its question, waiting for Allow or Don't Allow.
        case consent
        /// A page it asks you to look at or take over (show_tab).
        case page
        /// A step that submits, held until you say Submit (AgentAsk).
        case submit
        /// Its plan for your tabs, waiting for Arrange (AgentArrange).
        case arrange
    }

    let session: UUID
    let tab: Tab.ID?
    let kind: Kind
    /// Who asks, as the window calls it (AgentSession.name).
    let client: String
    /// What it asks, in a line.
    var text: String
    let since: Date

    /// The same need said again keeps this, so it replaces rather than stacks.
    var id: String { "\(session.uuidString)|\(tab?.uuidString ?? "")|\(kind.rawValue)" }

    /// The notification's title.
    var title: String {
        let name = client.isEmpty ? "An agent" : client
        switch kind {
        case .consent: return "\(name) wants to use Lun"
        case .page: return "\(name) needs you"
        case .submit: return "\(name) asks before submitting"
        case .arrange: return "\(name) asks to arrange your tabs"
        }
    }
}

@MainActor
final class AgentNeeds: ObservableObject {
    static let shared = AgentNeeds()

    /// What a notification's info says it is.
    static let kind = "agent"
    static let needKey = "search.need"

    /// Every need open now, oldest first.
    @Published private(set) var all: [AgentNeed] = []
    /// The Dock's badge as set: the count of open needs, or empty.
    private(set) var badge = ""
    /// The needs said in a notification, and not yet taken back.
    private var posted: Set<String> = []

    private init() {
        // Lun left with something still asked and not yet said: said now.
        NotificationCenter.default.addObserver(forName: NSApplication.didResignActiveNotification, object: nil,
                                               queue: .main) { _ in
            MainActor.assumeIsolated { AgentNeeds.shared.away() }
        }
    }

    func need(_ session: UUID, tab: Tab.ID?, _ kind: AgentNeed.Kind) -> AgentNeed? {
        all.first { $0.session == session && $0.tab == tab && $0.kind == kind }
    }

    func open(for tab: Tab.ID) -> AgentNeed? { all.first { $0.tab == tab } }

    /// The same, for one agent's card: a dev tab of yours is listed under
    /// each agent that works in it, and only one of them asks.
    func open(for tab: Tab.ID, of session: UUID) -> AgentNeed? { all.first { $0.tab == tab && $0.session == session } }

    /// Whether an agent is waiting on you for anything.
    func needs(_ session: UUID) -> Bool { all.contains { $0.session == session } }

    /// A need come up, or said again: the same one isn't counted twice, and
    /// its notification is replaced, not stacked.
    func raise(_ session: UUID, client: String, tab: Tab.ID? = nil, _ kind: AgentNeed.Kind, text: String) {
        let line = String(text.prefix(300))
        if let at = all.firstIndex(where: { $0.session == session && $0.tab == tab && $0.kind == kind }) {
            guard all[at].text != line else { return say(all[at]) }
            all[at].text = line
            posted.remove(all[at].id)
            say(all[at])
            return
        }
        let need = AgentNeed(session: session, tab: tab, kind: kind, client: client, text: line, since: Date())
        all.append(need)
        changed()
        say(need)
    }

    /// Resolved: answered, handed back, closed. Its notification goes too.
    func resolve(_ session: UUID, tab: Tab.ID? = nil, _ kind: AgentNeed.Kind) {
        drop { $0.session == session && $0.tab == tab && $0.kind == kind }
    }

    /// A page it asked you to look at: handed back, hidden or closed.
    func resolve(page tab: Tab.ID) { drop { $0.tab == tab && $0.kind == .page } }

    /// Every need of an agent: it is gone.
    func resolve(_ session: UUID) { drop { $0.session == session } }

    private func drop(_ which: (AgentNeed) -> Bool) {
        let gone = all.filter(which)
        guard !gone.isEmpty else { return }
        all.removeAll(where: which)
        let said = gone.map(\.id).filter { posted.remove($0) != nil }
        if !said.isEmpty { SiteNotifications.shared.withdraw(said.map(Self.identifier)) }
        changed()
    }

    static func identifier(_ need: String) -> String { "agent|\(need)" }

    private func changed() {
        // Its card says so, and the column makes room for the line.
        AgentControl.shared.objectWillChange.send()
        let count = all.count
        let label = count == 0 ? "" : "\(count)"
        guard label != badge else { return }
        badge = label
        // No bounce, no attention asked: the count alone.
        if !Store.testing { NSApp.dockTile.badgeLabel = label.isEmpty ? nil : label }
    }

    /// The window a need waits in: its tab's, or its agent's.
    private func window(of need: AgentNeed) -> (Browser, Tab?)? {
        if let id = need.tab, let browser = Browsers.all.first(where: { $0.tabs.contains { $0.id == id } }) {
            return (browser, browser.tabs.first { $0.id == id })
        }
        let browser = AgentControl.shared.sessions.first { $0.id == need.session }?.browser
        return browser.map { ($0, nil) }
    }

    /// Said in a notification unless you are looking at it: Lun in front,
    /// with its window key (and a tab of yours showing).
    private func say(_ need: AgentNeed) {
        guard !posted.contains(need.id) else { return }
        let place = window(of: need)
        if NSApp.isActive, let (browser, tab) = place, browser.window?.isKeyWindow == true,
           tab.map({ browser.visibleTabIDs.contains($0.id) }) ?? true { return }
        posted.insert(need.id)
        SiteNotifications.shared.mayNotify { [weak self] may in
            // Resolved meanwhile, or said again: nothing stale said.
            guard may, let self, self.posted.contains(need.id),
                  let now = self.all.first(where: { $0.id == need.id }) else { return }
            self.post(now, in: self.window(of: now))
        }
    }

    private func post(_ need: AgentNeed, in place: (Browser, Tab?)?) {
        let origin = place?.1?.address.flatMap { url -> String? in
            guard let scheme = url.scheme, let host = url.host() else { return nil }
            return Browser.origin(scheme, host, url.port ?? 0)
        } ?? ""
        var info: [String: Any] = ["search.kind": Self.kind, Self.needKey: need.id]
        if let tab = need.tab { info[SiteNotifications.senderKey] = tab.uuidString }
        SiteNotifications.shared.post(id: Self.identifier(need.id), title: need.title, body: need.text, origin: origin,
                                      tag: "", info: info)
    }

    /// Lun no longer in front: what is still open, said.
    private func away() {
        for need in all { say(need) }
    }

    /// Clicked: the window it waits in comes forward, on its tab, or on its
    /// page of its own in the stage. Lun is made active by the click itself
    /// (SiteNotifications.clicked): never by an agent's own code.
    static func clicked(_ info: [AnyHashable: Any]) {
        let id = (info[SiteNotifications.senderKey] as? String).flatMap(UUID.init(uuidString:))
        if let id, let browser = Browsers.all.first(where: { $0.tabs.contains { $0.id == id } }),
           let tab = browser.tabs.first(where: { $0.id == id }) {
            browser.select(tab)
            front(browser)
        } else if let id, let session = AgentControl.shared.sessions.first(where: { $0.own.contains(id) }),
                  let tab = session.ownPages.first(where: { $0.id == id }), let browser = session.browser {
            AgentControl.shared.look(at: tab, of: session)
            front(browser)
        } else if let key = info[needKey] as? String,
                  let need = shared.all.first(where: { $0.id == key }),
                  let browser = shared.window(of: need)?.0 {
            if need.kind == .arrange { AgentArrange.shared.bring(need.session) }
            front(browser)
        }
    }

    /// The window in front, even out of the Dock: a click that landed on a
    /// minimised window showed nothing.
    private static func front(_ browser: Browser) {
        if let window = browser.window, window.isMiniaturized { window.deminiaturize(nil) }
        Browsers.show(browser)
    }

    /// For the bench.
    var state: [String: Any] {
        ["badge": badge,
         "open": all.map { ["kind": $0.kind.rawValue, "client": $0.client, "text": $0.text,
                            "tab": $0.tab.map { String($0.uuidString.prefix(8)).lowercased() } ?? ""] }]
    }

    /// A test's clean slate.
    func resetForTest() {
        guard Store.testing else { return }
        all = []
        posted = []
        changed()
    }
}
