import Foundation
import WebKit

// A new space that starts with a copy of the sign-ins you have.
//
// A space is signed in where the profile's other spaces are, sharing their
// one store, or it has a store of its own, which used to start empty: signed
// out of everything, for wanting to be able to sign out of one thing. The
// third choice, as a space is made (NewSpaceCard), is a store of its own that
// starts with a copy. From then on the two know nothing of each other:
// nothing is kept in step, and signing out in one leaves the other as it is.
//
// Copied from the store the profile's spaces share (Profiles.store) and never
// another: not a space's own, whose sign-ins were kept apart on purpose, nor
// another profile's, a private window's or an agent's. The card says so.
//
// What can be copied is not everything. Cookies can, session cookies with
// them, but for the partitioned ones, which can't be set back as they were
// (SavedCookie.partitioned). Of the rest a site keeps, WebKit gives local
// storage, from macOS 26. IndexedDB it refuses (26.6), so a site that keeps
// its sign-in there still starts signed out: most sites, never all.
//
// Kept nowhere but in the new store, on this Mac: which way a space started
// is not written down, and a space that comes by iCloud starts empty.

/// A new space's sign-ins, chosen as it is made and only then.
enum SignInStart: CaseIterable {
    /// Those of the profile's other spaces: the same store.
    case shared
    /// A store of its own, starting with a copy of theirs.
    case copied
    /// A store of its own, starting empty.
    case fresh

    /// In the card, three to the column's width.
    var name: String {
        switch self {
        case .shared: "Shared"
        case .copied: "A copy"
        case .fresh: "Fresh"
        }
    }

    /// In the bar's row, with no heading over it and no line under it.
    var nameInBar: String {
        switch self {
        case .shared: "Signed in"
        case .copied: "A copy"
        case .fresh: "Signed out"
        }
    }

    /// In the sheet's menu, asked while the tabs are out of sight.
    var nameInMenu: String {
        switch self {
        case .shared: "Same as your other spaces"
        case .copied: "Its own, from a copy"
        case .fresh: "Its own, signed out"
        }
    }

    /// The line under the choice. A space with sign-ins of its own has its
    /// own history too (Spaces.history), but never its own bookmarks or
    /// extensions: those are its profile's, and it is here, taken for the
    /// one, that the other was missed (#1958). `home`: the space the copy is of, by name,
    /// where "your other spaces" could be taken for another (SignInCopy.home).
    /// `apart`: every space of the profile has sign-ins of its own, as in
    /// one made from a space (SpaceMove), so there are none to share or copy.
    func saying(home: String? = nil, apart: Bool = false) -> String {
        switch self {
        case .shared where apart: "Its own tabs and pins. " + SignInStart.noneShared
        case .copied where apart: "Its own sign-ins and history. " + SignInStart.noneShared
        case .shared: "Its own tabs and pins. Signed in wherever your other spaces are."
        case .copied:
            "Its own sign-ins and history, starting with a copy of the sign-ins in "
                + (home.map { "“\($0)”" } ?? "your other spaces")
                + ", for most sites. Signing out in one leaves the other. " + SignInStart.stillShared
        case .fresh: "Its own sign-ins and history, starting signed out. " + SignInStart.stillShared
        }
    }

    /// The store the profile's spaces would share is empty (Profiles.store).
    static let noneShared = "Your other spaces keep their sign-ins to themselves, so it starts signed out."

    /// What no space has of its own, and what does.
    static let stillShared = "Bookmarks and extensions stay shared: a profile has its own."
}

enum SignInCopy {
    /// How long a copy is given: past it the space is as it is, and Lun says
    /// so. Its pages wait for no more than a second of it (CookieGate).
    static let limit: TimeInterval = 10

    /// The space the copy is of, named only where it could be mistaken: one
    /// of the spaces has sign-ins of its own, and those are never copied.
    static func home(among spaces: [Space], owns: (UUID) -> Bool) -> String? {
        guard spaces.contains(where: { owns($0.id) }) else { return nil }
        return spaces.first { !owns($0.id) }?.name
    }

    /// Whether no space shares its sign-ins, so that a new one has none to
    /// share or to copy.
    static func apart(_ spaces: [Space], owns: (UUID) -> Bool) -> Bool {
        !spaces.isEmpty && spaces.allSatisfy { owns($0.id) }
    }

    /// What is copied of a store's cookies: every one that can be set back as
    /// it was and hasn't run out.
    static func cookies(of all: [HTTPCookie], at now: Date = Date()) -> [HTTPCookie] {
        all.filter { !SavedCookie.partitioned($0) && $0.expiresDate.map { $0 > now } ?? true }
    }

    /// Whether the copy got there: any of what was to be copied is in the new
    /// store, or there was nothing to copy. A site's cookie may be refused
    /// alone; none of them there is a copy that didn't work.
    static func arrived(_ wanted: [HTTPCookie], in store: [HTTPCookie]) -> Bool {
        guard !wanted.isEmpty else { return true }
        func place(_ cookie: HTTPCookie) -> [String] { [cookie.name, cookie.domain.lowercased(), cookie.path] }
        let there = Set(store.map(place))
        return wanted.contains { there.contains(place($0)) }
    }

    /// The sites the cookies are for, as example.com.
    static func sites(of cookies: [HTTPCookie]) -> Set<String> {
        let hosts = Set(cookies.map { $0.domain.lowercased() }).map { $0.hasPrefix(".") ? String($0.dropFirst()) : $0 }
        return Set(hosts.map(Vault.registrable))
    }

    /// Those of the copied sites that you have been to yourself, by the hosts
    /// in your history. Never one that was only framed in others.
    static func used(_ sites: Set<String>, been hosts: Set<String>) -> Set<String> {
        sites.intersection(hosts.map(Vault.registrable))
    }

    /// How far back a visit counts: as long as WebKit remembers one.
    static let remembers: TimeInterval = 30 * 24 * 3600

    /// What else of a store holds sign-ins.
    static let kinds = [WKWebsiteDataTypeLocalStorage, WKWebsiteDataTypeIndexedDBDatabases]

    /// `kinds`, as WebKit hands them over to be given to another store: held
    /// in memory alone. Each asked for by itself, since one kind it can't
    /// give fails the whole question; a later macOS that gives more is taken
    /// at its word. Nothing before macOS 26.
    @MainActor
    static func storage(of store: WKWebsiteDataStore) async -> [Data] {
        guard #available(macOS 26.0, *) else { return [] }
        var given: [Data] = []
        for kind in kinds {
            if let data = try? await store.fetchData(of: [kind]) { given.append(data) }
        }
        return given
    }

    /// Put in the new store. What a page there wrote under the same name
    /// goes: only one that loaded before the copy was through could have.
    @MainActor
    static func put(_ data: Data, in store: WKWebsiteDataStore) async {
        guard #available(macOS 26.0, *) else { return }
        try? await store.restoreData(data)
    }
}

extension Browser {
    static let copyFailed = "Couldn't copy your sign-ins. The new space starts signed out"

    /// The space just made, filled with a copy of the sign-ins its profile's
    /// spaces share. Called before anything is loaded in it.
    func copySignIns(to space: Space) {
        // Both stores told what they are to be told, and the last run's
        // session cookies on their way back into the one copied from.
        Store.network()
        let store = Spaces.store(for: space.id)
        SessionCookies.copy(from: Profiles.store(profileID), to: store) { [weak self] outcome in
            guard let self else { return }
            switch outcome {
            case .copied(let sites): markUsed(sites, in: store)
            // Once, and where it was asked for.
            case .failed: announce(Browser.copyFailed)
            // Signed out of everything meanwhile, or the space deleted.
            case .stopped: break
            }
        }
    }

    /// Tracking prevention wipes what a site it takes for a tracker keeps
    /// here, once nobody has used the site for a while, and the new store
    /// has seen nobody use any: Google's sign-in, framed on half the web,
    /// went from the copy within days (measured) for whoever hadn't clicked
    /// on it there yet. So the sites you have used are told as used, as they
    /// are in the store copied from; the trackers among the cookies aren't.
    private func markUsed(_ sites: Set<String>, in store: WKWebsiteDataStore) {
        guard !Store.keepsSignIns else { return }
        let been = Profiles.history(profileID).hosts(since: Date().addingTimeInterval(-SignInCopy.remembers))
        for site in SignInCopy.used(sites, been: been) {
            guard let url = URL(string: "https://\(site)/") else { continue }
            Store.interacted(with: url, in: store)
        }
    }
}
