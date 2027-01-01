import CryptoKit
import Foundation
import WebKit

// Which of your spaces an agent's live tab is for (open_tab with live).
//
// It was the one on screen, whatever the site: an agent sent to a work
// account opened it in Personal because that was the space last used, and
// stood at a sign-in page. Now the agent can name one (`space`); unnamed,
// what Lun knows of the address decides, each thing only among the spaces
// the one before it left:
//
//  1. where the account it is for is seen (`account`): in the title of a
//     page of that site, open or in the space's history;
//  2. your own link rules (SpaceRoutes);
//  3. the space an agent named for this site in this project before;
//  4. where you may be signed in at all, by the site's cookies;
//  5. where the site is open or pinned, the same path before the same site,
//     then where the cookies say most surely that you are signed in;
//  6. where you go there, by the space's own history;
//  7. the space the project's agent was last in, then the one on screen.
//
// The answer says which space and why, and names any other that could be
// meant, for the agent to check the account on the page and open it there
// instead. Nothing of a page or a cookie is handed over: only which of these
// held.

/// What Lun knows of one address in one space.
struct SpaceSigns: Equatable {
    var id: UUID
    var name: String
    var named = false
    var rule = false
    var account = false
    /// 2: a tab or pin under the same path's start; 1: on the same site.
    var open = 0
    /// 2: its cookies name somebody; 1: only a session, which many sites
    /// give a visitor too.
    var signedIn = 0
    /// Visits to the site in the space's history.
    var visits = 0
    var project = false
    var front = false

    /// Worth telling the agent of when another space was picked.
    var counts: Bool { named || rule || account || open > 0 || signedIn > 1 }

    /// Said to the agent, the strongest first.
    var why: [String] {
        var said: [String] = []
        if account { said.append("the account is seen here") }
        if rule { said.append("the person's link rule sends this site here") }
        if named { said.append("used for this site in this project before") }
        if open > 0 { said.append("the site is open or pinned here") }
        if signedIn > 0 { said.append(signedIn > 1 ? "signed in here, by its cookies" : "a session here, perhaps signed in") }
        if visits > 0 { said.append("visited here") }
        if project { said.append("this project's last space") }
        if front { said.append("on the person's screen") }
        return said
    }
}

struct SpaceChoice: Equatable {
    var space: SpaceSigns
    /// Others it could be, likeliest first.
    var others: [SpaceSigns]

    /// The space for what is known of each, in the order you have them; nil
    /// with none to choose from.
    static func pick(_ all: [SpaceSigns]) -> SpaceChoice? {
        var left = all
        func keep(_ holds: (SpaceSigns) -> Bool) {
            let met = left.filter(holds)
            if !met.isEmpty { left = met }
        }
        keep(\.account)
        keep(\.rule)
        keep(\.named)
        // Signed out of it, an open tab says nothing.
        keep { $0.signedIn > 0 }
        let nearest = left.map(\.open).max() ?? 0
        if nearest > 0 { keep { $0.open == nearest } }
        let surest = left.map(\.signedIn).max() ?? 0
        if surest > 0 { keep { $0.signedIn == surest } }
        // Three times as often says more than once more.
        let most = left.map(\.visits).max() ?? 0
        if most > 0 { keep { $0.visits * 3 > most } }
        keep(\.project)
        keep(\.front)
        guard let space = left.first else { return nil }
        // Only a session says little where this one has more than that.
        let others = all.filter { $0.id != space.id && ($0.counts || ($0.signedIn > 0 && space.signedIn < 2)) }
            .enumerated().sorted { a, b in
                let (x, y) = (weight(a.element), weight(b.element))
                return x == y ? a.offset < b.offset : x > y
            }.map(\.element)
        return SpaceChoice(space: space, others: others)
    }

    /// Where to open it next when `space` turned out to want a sign-in,
    /// likeliest first. Also those not worth naming beside it (`others`):
    /// what spoke for it, an old cookie perhaps, was wrong.
    static func next(after space: UUID, among all: [SpaceSigns]) -> [SpaceSigns] {
        all.filter { $0.id != space && ($0.signedIn > 0 || $0.account || $0.open > 0) }
            .enumerated().sorted { a, b in
                let (x, y) = (weight(a.element), weight(b.element))
                return x == y ? a.offset < b.offset : x > y
            }.map(\.element)
    }

    private static func weight(_ signs: SpaceSigns) -> Int {
        (signs.account ? 32 : 0) + (signs.rule ? 16 : 0) + (signs.named ? 8 : 0)
            + signs.signedIn * 2 + signs.open
    }

    /// What the answer to open_tab says of it.
    var said: [String: Any] {
        var out: [String: Any] = ["space": space.name]
        if let why = space.why.first { out["spaceWhy"] = why }
        guard !others.isEmpty else { return out }
        out["otherSpaces"] = others.map { ["space": $0.name, "why": $0.why] as [String: Any] }
        out["spaceHint"] = "Check the account shown on the page. If it is the wrong one, open_tab again with space set to another of these."
        return out
    }

    // MARK: signs

    /// How near a page at `page` is to `url`: 2 under the same first part of
    /// its path, 1 on the same site (www. aside; other subdomains are other sites), else 0.
    static func near(_ page: URL?, _ url: URL) -> Int {
        guard let page, let a = SpaceRoutes.site(of: page), let b = SpaceRoutes.site(of: url), a == b,
              (page.port ?? 0) == (url.port ?? 0) else { return 0 }
        func first(_ url: URL) -> String? { url.pathComponents.first { $0 != "/" }?.lowercased() }
        guard let mine = first(url) else { return 1 }
        return first(page) == mine ? 2 : 1
    }

    /// How sure these cookies, the ones a request to the site would carry,
    /// are that somebody is signed in (SpaceSigns.signedIn). A guess from
    /// their names, never more: it orders the spaces, and the page shows the
    /// account.
    static func signedIn(_ cookies: [(name: String, httpOnly: Bool, length: Int)]) -> Int {
        cookies.map { cookie in
            let name = cookie.name.lowercased()
            // "logged_in=no" is no sign-in, nor is a flag.
            guard cookie.length >= 8, !visitors.contains(where: name.contains) else { return 0 }
            if somebody.contains(where: name.contains) || exactly.contains(name) { return 2 }
            return cookie.httpOnly && sessions.contains(where: name.contains) ? 1 : 0
        }.max() ?? 0
    }

    private static let somebody = ["auth", "token", "login", "logged", "user", "account", "jwt", "remember", "identity", "psid", "apisid"]
    /// Google's, Facebook's, LinkedIn's and Slack's own.
    private static let exactly: Set<String> = ["sid", "hsid", "ssid", "osid", "c_user", "xs", "li_at", "d"]
    private static let sessions = ["sess", "sid"]
    private static let visitors = ["csrf", "xsrf", "consent", "cf_", "__cf", "_ga", "_gid", "visitor", "anon", "guest", "device",
                                   "experiment", "analytics", "track", "locale", "nonce", "preauth", "pre_auth", "prelogin", "user_agent",
                                   "user_pref", "user_id_hash"]

    /// Whether `title` shows `account`: its address, or the part before the @.
    static func shows(_ title: String, _ account: String) -> Bool {
        let wanted = account.trimmingCharacters(in: .whitespaces).lowercased()
        return wanted.count >= 3 && title.lowercased().contains(wanted)
    }

    // MARK: what was named before

    /// Kept by project and site: a space an agent named, so the next one
    /// starts there. The newest last, no more than `most`. Hashed: the list
    /// isn't a second history of where an agent went.
    struct Memory: Codable, Equatable {
        struct Entry: Codable, Equatable {
            var key: String
            var space: UUID
        }

        static let most = 300
        var entries: [Entry] = []

        /// `site` nil: the last space of the project, whatever the site.
        static func key(_ project: String, _ site: String?) -> String {
            SHA256.hash(data: Data("\(project)\n\(site ?? "")".utf8)).prefix(16).map { String(format: "%02x", $0) }.joined()
        }

        func space(project: String, site: String?) -> UUID? {
            let key = Self.key(project, site)
            return entries.last { $0.key == key }?.space
        }

        mutating func keep(_ space: UUID, project: String, site: String?) {
            let key = Self.key(project, site)
            entries.removeAll { $0.key == key }
            entries.append(Entry(key: key, space: space))
            if entries.count > Self.most { entries.removeFirst(entries.count - Self.most) }
        }
    }
}

/// The spaces of a window, looked at for an agent.
@MainActor
enum AgentSpaces {
    private static let key = "agents.spaces"

    static var memory: SpaceChoice.Memory {
        get { Store.settings.data(forKey: key).flatMap { try? JSONDecoder().decode(SpaceChoice.Memory.self, from: $0) } ?? .init() }
        set { Store.settings.set(try? JSONEncoder().encode(newValue), forKey: key) }
    }

    /// The space called `name`, in any case.
    static func named(_ name: String, in browser: Browser) -> Space? {
        let wanted = name.trimmingCharacters(in: .whitespaces)
        return browser.agentSpaces.first { $0.name.compare(wanted, options: [.caseInsensitive, .diacriticInsensitive]) == .orderedSame }
    }

    @available(macOS 15.4, *)
    private static func cookies(for url: URL, in space: UUID) async -> [HTTPCookie] {
        await ExtensionFetch.cookies(for: url, in: Spaces.store(for: space))
    }

    /// What is known of `url` in each of the window's spaces.
    static func signs(for url: URL?, account: String?, project: String, in browser: Browser) async -> [SpaceSigns] {
        let memory = memory
        let site = url.flatMap(SpaceRoutes.site(of:))
        let named = site.flatMap { memory.space(project: project, site: $0) }
        let last = memory.space(project: project, site: nil)
        let rule = url.flatMap { SpaceRoutes.space(for: $0)?.id }
        var all: [SpaceSigns] = []
        for space in browser.agentSpaces {
            var signs = SpaceSigns(id: space.id, name: space.name)
            signs.named = space.id == named
            signs.rule = space.id == rule
            signs.project = space.id == last
            signs.front = space.id == browser.spaceID
            if let url, let site {
                // Read from its file if this window hasn't yet.
                let row = space.id == browser.spaceID ? browser.tabs : (browser.parked[space.id] ?? browser.loadRow(space.id)).tabs
                let tabs = row.filter { !$0.shy }
                signs.open = tabs.map { SpaceChoice.near($0.address, url) }.max() ?? 0
                let history = Spaces.history(for: space.id)
                await history.ready()
                let visits = history.visits(to: site)
                signs.visits = visits.count
                if let account {
                    signs.account = tabs.contains { SpaceChoice.near($0.address, url) > 0 && SpaceChoice.shows($0.title, account) }
                        || visits.titles.contains { SpaceChoice.shows($0, account) }
                }
                if #available(macOS 15.4, *) {
                    signs.signedIn = SpaceChoice.signedIn(await cookies(for: url, in: space.id).map { ($0.name, $0.isHTTPOnly, $0.value.count) })
                }
            }
            all.append(signs)
        }
        return all
    }
}

extension Browser {
    /// The spaces an agent's live tab can be in: this window's, none with
    /// spaces off or in a private window.
    var agentSpaces: [Space] { prefs.usesSpaces && !isPrivate ? spaces : [] }

    /// Those of an agent's pages that belong in the space on screen: a live
    /// one in the space it is signed in to, any other where the agent is
    /// (`home`). One whose space is gone is listed wherever you are.
    func agentPagesHere(_ pages: [Tab], home: UUID?) -> [Tab] {
        let known = Set(agentSpaces.map(\.id))
        guard known.count > 1 else { return pages }
        return pages.filter { tab in
            guard let at = tab.agentSpace ?? home, known.contains(at) else { return true }
            return at == washSpace.id
        }
    }
}
