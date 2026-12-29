import AppKit
import SwiftUI

// Send links to a space (idea 255; #595, #721): links to chosen sites open
// in their space, with its sign-ins, as Arc's Air Traffic Control does.
// After @AdityaAmitK's #596 and #722, made smaller.
//
// Off unless turned on in Settings › Spaces & Pins, and only with spaces on.
// A rule names one thing about a link and a space:
//
// - the app it came from (its bundle id: "com.tinyspeck.slackmacgap");
// - what its address starts with, host and path: "github.com/acme";
// - what its host contains: "github", as Arc's "Domain contains";
// - its site, its subdomains with it: "notion.so".
//
// They are tried in that order, and the first kind that has a rule for the
// link decides: where a link came from was asked for on purpose, and a
// longer address says more than a word in it, which says more than a whole
// site. Within a kind the longest value wins (docs.google.com over
// google.com); two of one length, possible only for Contains, go to the one
// listed first. So the list's order hardly ever matters, and Settings lists
// the rules in the order they are tried rather than asking for one.
//
// It sends:
//
// - a link from another app (Search as the Mac's browser);
// - a link a page opens in a new tab — a target="_blank" click, ⌘-click,
//   the middle button, Open Link in New Tab — from a page in another space.
//   No app handed that one over, so From app rules never meet it.
//
// The tab opens in that space, and the window that has it, or this one
// switched to it, comes to it. A link followed in its own tab, an address
// typed, a private tab's links, a window the page sizes ("Sign in with…",
// which needs its opener) and anything that isn't http or https stay where
// they are. A rule whose space has gone is passed over, as if it weren't
// there: the next rule that meets the link decides, or it opens as it
// always did. A link wrapped in Microsoft's Safe Links, as Teams and Outlook
// hand them over, is met by the address inside it.
//
// Everything else, if chosen: a web link from another app that no rule
// names opens in that one space, the way Arc sends everything else to one.
// Only links from other apps: a page's new-tab links with no rule stay in
// its space, or every link a page opened would leave it. A small window or
// the panel asking which space, if on, still comes first for those.
//
// After a tab is moved to another space, the window offers the rule that
// would have sent it there (Dia's way), once per site (see offer).

struct SpaceRoute: Equatable, Identifiable {
    /// What a rule looks at, in the order the kinds are tried.
    enum Kind: String, CaseIterable {
        /// The app that handed the link over, by its bundle id.
        case app
        /// The start of the address, host and path: "github.com/acme".
        case starts
        /// A part of the host: "github".
        case contains
        /// A host and its subdomains: "notion.so".
        case site
    }

    var kind: Kind
    /// The site, the start of an address, the part of a host, lowercased,
    /// or the app's bundle id as the app gives it.
    var value: String
    var space: UUID
    /// One rule per thing a rule can name: a bundle id in any case is the
    /// same app.
    var id: String { kind.rawValue + " " + value.lowercased() }

    /// As it is kept in the settings: a plain dictionary, readable with
    /// `defaults read`. A site rule is kept as it always was, so a build
    /// from before the other kinds still reads it; the others carry their
    /// kind, and an older build, finding no site, leaves them out rather
    /// than reading them as something else.
    var plist: [String: String] {
        kind == .site ? ["site": value, "space": space.uuidString]
            : ["kind": kind.rawValue, "value": value, "space": space.uuidString]
    }

    init(_ kind: Kind, _ value: String, space: UUID) {
        self.kind = kind
        self.value = value
        self.space = space
    }

    init(site: String, space: UUID) {
        self.init(.site, site, space: space)
    }

    init?(plist: Any) {
        guard let entry = plist as? [String: String], let space = entry["space"].flatMap(UUID.init) else { return nil }
        if let site = entry["site"] {
            guard let site = SpaceRoutes.site(site) else { return nil }
            self.init(site: site, space: space)
            return
        }
        // A kind this build doesn't know, one a later build wrote, is left
        // out too.
        guard let kind = entry["kind"].flatMap(Kind.init(rawValue:)), kind != .site,
              let value = entry["value"].flatMap({ SpaceRoutes.value($0, as: kind) })
        else { return nil }
        self.init(kind, value, space: space)
    }
}

enum SpaceRoutes {
    static let key = "spaces.links"
    static let rulesKey = "spaces.links.rules"
    static let otherKey = "spaces.links.other"
    /// The sites a moved tab's offer was answered Not Now for.
    static let declinedKey = "spaces.links.declined"

    // MARK: - sites

    /// What was typed, as the site a rule keeps: "https://www.Notion.so/x",
    /// "notion.so" and "*.notion.so" are all "notion.so". Nil for anything
    /// that isn't a host.
    static func site(_ typed: String) -> String? {
        var text = typed.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if text.hasPrefix("*.") { text.removeFirst(2) }
        guard !text.isEmpty else { return nil }
        if !text.contains("://") { text = "https://" + text }
        guard let host = URLComponents(string: text)?.host else { return nil }
        return clean(host)
    }

    /// The site of a web address; nil for anything but http and https.
    static func site(of url: URL) -> String? {
        guard ["http", "https"].contains(url.scheme?.lowercased() ?? ""), let host = url.host else { return nil }
        return clean(host.lowercased())
    }

    /// A web address as a Starts with rule reads it: its site and its path,
    /// lowercased, with no scheme, port, query or fragment.
    static func address(of url: URL) -> String? {
        guard let host = site(of: url) else { return nil }
        let path = URLComponents(url: url, resolvingAgainstBaseURL: false)?.percentEncodedPath ?? ""
        return (host + path).lowercased()
    }

    /// What was typed, as the value a rule of that kind keeps; nil for what
    /// no rule of it could use.
    static func value(_ typed: String, as kind: SpaceRoute.Kind) -> String? {
        let text = typed.trimmingCharacters(in: .whitespacesAndNewlines)
        switch kind {
        case .site:
            return site(text)
        case .starts:
            // "https://www.GitHub.com/Acme" is "github.com/acme", read as an
            // address is.
            var whole = text.lowercased()
            guard !whole.isEmpty else { return nil }
            if !whole.contains("://") { whole = "https://" + whole }
            guard let parts = URLComponents(string: whole), ["http", "https"].contains(parts.scheme ?? ""),
                  let host = parts.host.flatMap(clean)
            else { return nil }
            return host + parts.percentEncodedPath
        case .contains:
            // A part of a host: what a host is made of, and nothing else.
            let part = text.lowercased()
            guard !part.isEmpty, part.allSatisfy({ $0.isLetter || $0.isNumber || $0 == "-" || $0 == "." }) else { return nil }
            return part
        case .app:
            guard !text.isEmpty, !text.hasPrefix("."), !text.hasSuffix("."),
                  text.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-" || $0 == "." || $0 == "_") })
            else { return nil }
            return text
        }
    }

    private static func clean(_ host: String) -> String? {
        var host = host.trimmingCharacters(in: CharacterSet(charactersIn: "[]"))
        if host.hasSuffix(".") { host.removeLast() }
        if host.hasPrefix("www."), host.dropFirst(4).contains(".") { host.removeFirst(4) }
        guard !host.isEmpty, host.count <= 253,
              host.allSatisfy({ $0.isLetter || $0.isNumber || $0 == "-" || $0 == "." || $0 == ":" })
        else { return nil }
        // An IPv6 address as it is; a name has no empty label, and one with
        // no dot is only ever localhost.
        if host.contains(":") { return host }
        guard host.split(separator: ".", omittingEmptySubsequences: false).allSatisfy({ !$0.isEmpty }),
              host.contains(".") || host == "localhost"
        else { return nil }
        return host
    }

    // MARK: - matching

    /// The rule for an address, and the app that handed it over if one did:
    /// of the first kind with a rule that meets it (see the top of this
    /// file), the one with the longest value, the first listed of two as
    /// long. A link Microsoft wrapped is met by where it goes; only when no
    /// rule has that, by the wrapper's own address.
    static func match(_ url: URL, from app: String? = nil, in routes: [SpaceRoute]) -> SpaceRoute? {
        if let target = unwrapped(url), let route = met(target, from: app, in: routes) { return route }
        return met(url, from: app, in: routes)
    }

    /// Where a Safe Links address goes (upstream Search #2894): Teams and
    /// Outlook hand over links to every site under one host of Microsoft's,
    /// with the real address in `url=`. Only read to pick the space: the tab
    /// still opens the address as it came, so Microsoft's check runs. nil
    /// for any other address, and for a target that isn't a web page.
    static func unwrapped(_ url: URL) -> URL? {
        guard let host = site(of: url) else { return nil }
        let wraps = host.hasSuffix(".safelinks.protection.outlook.com") || host == "safelinks.protection.outlook.com"
            || (host == "statics.teams.cdn.office.net" && url.path.lowercased().hasSuffix("/atp-safelinks.html"))
        guard wraps,
              let text = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?
                  .first(where: { $0.name.lowercased() == "url" })?.value,
              let target = URL(string: text), site(of: target) != nil
        else { return nil }
        // Teams wraps a link from a mail that Outlook has wrapped already.
        // Each target is shorter than its wrapper, so this ends.
        return unwrapped(target) ?? target
    }

    private static func met(_ url: URL, from app: String?, in routes: [SpaceRoute]) -> SpaceRoute? {
        guard let host = site(of: url), let address = address(of: url) else { return nil }
        let app = app?.lowercased()
        for kind in SpaceRoute.Kind.allCases {
            var best: SpaceRoute?
            for route in routes where route.kind == kind && meets(route, host: host, address: address, app: app) {
                if route.value.count > best?.value.count ?? -1 { best = route }
            }
            if let best { return best }
        }
        return nil
    }

    private static func meets(_ route: SpaceRoute, host: String, address: String, app: String?) -> Bool {
        switch route.kind {
        case .app: return app == route.value.lowercased()
        case .starts: return address.hasPrefix(route.value)
        case .contains: return host.contains(route.value)
        case .site: return host == route.value || (!host.contains(":") && host.hasSuffix("." + route.value))
        }
    }

    /// The space a rule sends an address to: only while the setting and
    /// spaces are both on, and only a space that is still there.
    static func space(for url: URL, from app: String? = nil, routes: [SpaceRoute], on: Bool,
                      spaces: [UUID: Space]) -> Space? {
        guard on else { return nil }
        return match(url, from: app, in: routes.filter { spaces[$0.space] != nil }).flatMap { spaces[$0.space] }
    }

    @MainActor static func space(for url: URL, from app: String? = nil) -> Space? {
        let prefs = Shared.prefs
        return space(for: url, from: app, routes: prefs.spaceRoutes, on: prefs.usesSpaces && prefs.sendsLinksToSpaces,
                     spaces: Spaces.known)
    }

    /// The space a link from another app is sent to: its rule's, else the
    /// one chosen for everything else, if it is a web link and that space
    /// is still there.
    static func space(forOutside url: URL, from app: String? = nil, routes: [SpaceRoute], other: UUID?, on: Bool,
                      spaces: [UUID: Space]) -> Space? {
        guard on, site(of: url) != nil else { return nil }
        return space(for: url, from: app, routes: routes, on: on, spaces: spaces) ?? other.flatMap { spaces[$0] }
    }

    @MainActor static func space(forOutside url: URL, from app: String? = nil) -> Space? {
        let prefs = Shared.prefs
        return space(forOutside: url, from: app, routes: prefs.spaceRoutes, other: prefs.spaceForOtherLinks,
                     on: prefs.usesSpaces && prefs.sendsLinksToSpaces, spaces: Spaces.known)
    }

    // MARK: - changing them

    /// The rules with `rule` in them: in the place of the one it replaces,
    /// or of the rule it names the same thing as, else at the end. One
    /// thing has one rule, so any other for the same thing goes.
    static func putting(_ rule: SpaceRoute, replacing old: SpaceRoute.ID? = nil, in routes: [SpaceRoute]) -> [SpaceRoute] {
        var routes = routes
        let place = old.flatMap { id in routes.firstIndex { $0.id == id } } ?? routes.firstIndex { $0.id == rule.id }
        if let place { routes[place] = rule } else { routes.append(rule) }
        let kept = place ?? routes.count - 1
        return routes.enumerated().filter { $0.offset == kept || $0.element.id != rule.id }.map(\.element)
    }

    @MainActor static func put(_ rule: SpaceRoute, replacing old: SpaceRoute.ID? = nil) {
        Shared.prefs.spaceRoutes = putting(rule, replacing: old, in: Shared.prefs.spaceRoutes)
    }

    /// One site to one space, in place of any rule the site had.
    @MainActor static func set(_ site: String, to space: UUID) {
        put(SpaceRoute(site: site, space: space))
    }

    @MainActor static func remove(_ site: String) {
        Shared.prefs.spaceRoutes.removeAll { $0.kind == .site && $0.value == site }
    }

    @MainActor static func remove(_ rule: SpaceRoute) {
        Shared.prefs.spaceRoutes.removeAll { $0.id == rule.id }
    }

    // MARK: - offered after a move

    /// The site to offer a rule for once tabs have been moved to `space`:
    /// theirs, when they are all of one site. None for a private tab, a page
    /// of Search's own or anything else that isn't a web page, with spaces
    /// off, for a site answered Not Now before, or when the rules already
    /// send every one of them there.
    static func offer(moving: [(url: URL?, shy: Bool)], to space: UUID, routes: [SpaceRoute], declined: Set<String>,
                      spaces: Bool) -> String? {
        guard spaces, !moving.isEmpty, !moving.contains(where: \.shy) else { return nil }
        let sites = moving.map { $0.url.flatMap(site(of:)) }
        guard let site = sites.first ?? nil, sites.allSatisfy({ $0 == site }), !declined.contains(site),
              !moving.allSatisfy({ $0.url.flatMap { match($0, in: routes) }?.space == space })
        else { return nil }
        return site
    }

    // MARK: - in words

    /// A rule's kind, as the pop-up that picks it says it.
    static func name(of kind: SpaceRoute.Kind) -> String {
        switch kind {
        case .site: return "Site"
        case .contains: return "Contains"
        case .starts: return "Starts with"
        case .app: return "From app"
        }
    }

    /// A rule, as its line in Settings names it.
    @MainActor static func title(of route: SpaceRoute) -> String {
        switch route.kind {
        case .site: return route.value
        case .contains: return "Address contains “\(route.value)”"
        case .starts: return "Address starts with \(route.value)"
        case .app: return "Links from \(appName(route.value) ?? route.value)"
        }
    }

    /// What a field for a kind's value shows before anything is typed.
    static func placeholder(for kind: SpaceRoute.Kind) -> String {
        switch kind {
        case .site: return "notion.so"
        case .contains: return "github"
        case .starts: return "github.com/acme"
        case .app: return "com.apple.mail"
        }
    }

    /// An app on this Mac a From app rule can name.
    struct App: Hashable {
        let id: String
        let name: String
    }

    /// An app's name, from its bundle id, if it is on this Mac.
    @MainActor static func appName(_ id: String) -> String? {
        NSWorkspace.shared.urlForApplication(withBundleIdentifier: id).map {
            FileManager.default.displayName(atPath: $0.path).replacingOccurrences(of: ".app", with: "")
        }
    }

    /// The apps to choose from: those running with a window of their own,
    /// then the others in the Applications folders, by name. Never Search.
    @MainActor static func apps() -> (running: [App], installed: [App]) {
        let own = Bundle.main.bundleIdentifier
        var seen: Set<String> = []
        let running = NSWorkspace.shared.runningApplications
            .filter { $0.activationPolicy == .regular }
            .compactMap { app in app.bundleIdentifier.map { App(id: $0, name: app.localizedName ?? $0) } }
            .filter { $0.id != own && seen.insert($0.id.lowercased()).inserted }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        let folders = [URL(fileURLWithPath: "/Applications"), URL(fileURLWithPath: "/Applications/Utilities"),
                       URL(fileURLWithPath: "/System/Applications"), URL(fileURLWithPath: "/System/Applications/Utilities"),
                       FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Applications")]
        // In steps with their types said: as one chain, the CI's compiler
        // gave up type-checking it.
        let bundles: [URL] = folders
            .flatMap { (try? FileManager.default.contentsOfDirectory(at: $0, includingPropertiesForKeys: nil)) ?? [] }
            .filter { $0.pathExtension == "app" }
        var installed: [App] = []
        for url in bundles {
            guard let id = Bundle(url: url)?.bundleIdentifier, id != own, seen.insert(id.lowercased()).inserted else { continue }
            let name = FileManager.default.displayName(atPath: url.path).replacingOccurrences(of: ".app", with: "")
            installed.append(App(id: id, name: name))
        }
        installed.sort { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        return (running, installed)
    }

    // MARK: - windows

    /// The window that is to show `space`: one on screen already in it, the
    /// one in front first, never a private one, which only has the space of
    /// the window it was opened over; otherwise `source`, or a window of the space's
    /// profile, switched to it. Nil if it couldn't be.
    @MainActor static func window(for space: Space, from source: Browser) -> Browser? {
        let windows = ([Browsers.front].compactMap { $0 } + Browsers.all.reversed()).filter { $0.isOpen && !$0.isPopup && !$0.isPrivate }
        if let shown = windows.first(where: { $0.spaceID == space.id }) { return shown }
        let window = space.profileID == source.profileID ? source : Browsers.open(profile: space.profileID)
        guard window.prefs.usesSpaces else { return nil }
        window.switchSpace(to: space.id)
        // With profiles in one window, the switch can bring that profile's
        // window into this one's place (see OneWindow.swift).
        return ([window] + Browsers.all.reversed()).first { $0.isOpen && !$0.isPopup && !$0.isPrivate && $0.spaceID == space.id }
    }

    /// The spaces a rule can name, with the profile's name before each once
    /// there is more than one profile.
    @MainActor static var choices: [(id: UUID, name: String)] {
        let profiles = Profiles.shared
        return Spaces.read().map { space in
            (space.id, profiles.several ? "\(profiles.profile(space.profileID).name) › \(space.name)" : space.name)
        }
    }
}

extension Browser {
    /// For a link from another app, and the app's bundle id where the link
    /// said: the window a rule, or the space for everything else, sends it
    /// to, already in its space. Nil to open it as always.
    func routed(_ url: URL, from app: String? = nil) -> Browser? {
        guard !isPopup, let space = SpaceRoutes.space(forOutside: url, from: app), space.id != spaceID else { return nil }
        return SpaceRoutes.window(for: space, from: self)
    }

    /// After tabs were moved to another space: "Always open notion.so in
    /// Work?" over the foot of the window, when SpaceRoutes.offer says so.
    /// It asks nothing of you: it goes by itself after a while, and only
    /// Not Now is remembered.
    func offerRule(after moved: [Tab], to id: UUID) {
        guard let space = spaces.first(where: { $0.id == id }),
              let site = SpaceRoutes.offer(moving: moved.map { ($0.address, $0.shy || $0.bench) }, to: id,
                                           routes: prefs.spaceRoutes.filter { Spaces.known[$0.space] != nil },
                                           declined: prefs.declinedRuleSites, spaces: prefs.usesSpaces)
        else { return }
        let offer = RuleOffer(site: site, space: id, name: space.name)
        ruleOffer = offer
        DispatchQueue.main.asyncAfter(deadline: .now() + RuleOffer.stays) { [weak self] in
            if self?.ruleOffer == offer { self?.ruleOffer = nil }
        }
    }

    /// Add Rule, or Not Now. Add Rule turns Send links to a space on if it
    /// was off, and says so: a rule made while it is off would send
    /// nothing, and nothing would say why.
    func answerRuleOffer(add: Bool) {
        guard let offer = ruleOffer else { return }
        ruleOffer = nil
        guard add else {
            prefs.declinedRuleSites.insert(offer.site)
            return
        }
        prefs.spaceRoutes = SpaceRoutes.putting(SpaceRoute(site: offer.site, space: offer.space), in: prefs.spaceRoutes)
        if prefs.sendsLinksToSpaces {
            announce("\(offer.site) opens in \(offer.name) from now on", about: "space rule")
        } else {
            prefs.sendsLinksToSpaces = true
            announce("Send links to a space is on: \(offer.site) opens in \(offer.name)", about: "space rule")
        }
    }

    /// A link a page opens in a new tab, opened in front in the space a rule
    /// sends it to. False when no rule sends it out of the page's space.
    func sendToSpace(_ url: URL, from source: Tab?) -> Bool {
        guard !isPopup, let source, !source.shy, let space = SpaceRoutes.space(for: url) else { return false }
        // A small window's page is in the space chosen for it, if one was.
        let here = parked.first { $0.value.tabs.contains { $0 === source } }?.key
            ?? LittleWindow.holding(source.id)?.chosenSpace ?? spaceID
        guard space.id != here, let target = SpaceRoutes.window(for: space, from: self) else { return false }
        target.open(url, foreground: true).errand.link = true
        if target !== self { Browsers.show(target) }
        return true
    }

    /// A link a small window's page opens in a new tab, opened in front as
    /// sendToSpace opens one: in the space a rule sends it to, else the
    /// space chosen for that window (see Links.open). False when none was
    /// chosen, or this window shows the chosen space and isn't tucked: the
    /// page has its sign-ins, and the tab opens here as always. Never here
    /// instead: a space gone is asked about again, as Open in Search asks
    /// (LittleWindow.keep); with spaces off, nothing opens.
    func sendToChosenSpace(_ url: URL, from source: Tab?) -> Bool {
        guard let source, let chosen = LittleWindow.holding(source.id)?.chosenSpace else { return false }
        // Tucked: the browser kept out of sight for another profile's small
        // window, maybe at the chosen space itself (see Browsers.outOfSight).
        guard chosen != spaceID || tucked else { return false }
        let space = SpaceRoutes.space(for: url)?.id ?? chosen
        guard let target = Browsers.window(showing: space) else {
            if Spaces.known[space] == nil { LinkChooserPanel.shared.ask(url, sender: nil) }
            return true
        }
        target.open(url, foreground: true).errand.link = true
        if target !== self { Browsers.show(target) }
        return true
    }
}

/// What a window offers after a tab was moved (Browser.offerRule).
struct RuleOffer: Equatable {
    let site: String
    let space: UUID
    let name: String
    /// How long it waits for an answer before it goes, unanswered.
    static let stays: TimeInterval = 12
}

/// The offer at the foot of the window, among what rises from the bottom
/// edge there (ContentView.bars), drawn as the Web Store's offer is.
struct RuleOfferBar: View {
    @ObservedObject var browser: Browser

    var body: some View {
        if let offer = browser.ruleOffer {
            RuleOfferPill(offer: offer) { browser.answerRuleOffer(add: $0) }
                .transition(.bar(.bottom))
        }
    }
}

/// The offer itself, apart from the window, for a picture of it.
struct RuleOfferPill: View {
    let offer: RuleOffer
    let answer: (Bool) -> Void

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: "arrow.triangle.branch")
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(Palette.muted)
            Text("Always open \(offer.site) in \(offer.name)?")
                .font(.system(size: 12.5))
                .foregroundStyle(Palette.ink)
                .lineLimit(1)
                .truncationMode(.middle)
            HStack(spacing: 6) {
                Pill("Not Now") { answer(false) }
                Pill("Add Rule", filled: true) { answer(true) }
            }
        }
        .padding(.leading, 16)
        .padding(.trailing, 10)
        .padding(.vertical, 9)
        .elevated(.float, in: Capsule())
        .help("Links to \(offer.site) from other apps, and from pages in other spaces, would open in \(offer.name)")
    }
}

/// Settings › Spaces & Pins, under Send links to a space: each rule and its
/// space, in the order they are tried, each to change in place or remove; a
/// line to add one; and where everything else from other apps goes.
struct SpaceRouteList: View {
    @ObservedObject var prefs: Preferences
    @ObservedObject private var profiles = Profiles.shared
    /// The rule whose line is open to be changed, if one is.
    @State private var editing: SpaceRoute.ID?

    var body: some View {
        let choices = SpaceRoutes.choices
        ForEach(SpaceRoutes.listed(prefs.spaceRoutes)) { route in
            Rule()
            if editing == route.id {
                SpaceRuleEditor(choices: choices, editing: route) { changed in
                    if let changed { SpaceRoutes.put(changed, replacing: route.id) }
                    editing = nil
                }
            } else {
                Line(SpaceRoutes.title(of: route), choices.first { $0.id == route.space }.map { "Opens in \($0.name)" }
                     ?? "Its space is gone, so links open as usual") {
                    HStack(spacing: 6) {
                        Pill("Edit") { editing = route.id }
                        Pill("Remove") {
                            if editing == route.id { editing = nil }
                            SpaceRoutes.remove(route)
                        }
                    }
                }
            }
        }
        Rule()
        SpaceRuleEditor(choices: choices, editing: nil) { if let rule = $0 { SpaceRoutes.put(rule) } }
        Rule()
        Line("Everything else", "Default space for links that match no rule") {
            // A deleted space shows as Current space, which is where links go then.
            PopUp("Everything else", shows: choices.first { $0.id == prefs.spaceForOtherLinks }?.name ?? "Current space", selection: Binding(
                get: { prefs.spaceForOtherLinks.flatMap { id in choices.contains { $0.id == id } ? id : nil } },
                set: { prefs.spaceForOtherLinks = $0 })) {
                Text("Current space").tag(UUID?.none)
                Divider()
                ForEach(choices, id: \.id) { Text($0.name).tag(Optional($0.id)) }
            }
        }
    }
}

extension SpaceRoutes {
    /// The rules in the order they are tried, kind by kind; as they were
    /// added within a kind, where the order only breaks a tie.
    static func listed(_ routes: [SpaceRoute]) -> [SpaceRoute] {
        SpaceRoute.Kind.allCases.flatMap { kind in routes.filter { $0.kind == kind } }
    }
}

/// The line that makes a rule, or changes one in place: its kind, what it
/// looks for — typed, or for From app an app picked from those on this Mac
/// — and its space. Nil to `done` is Cancel.
struct SpaceRuleEditor: View {
    let choices: [(id: UUID, name: String)]
    let editing: SpaceRoute?
    let done: (SpaceRoute?) -> Void

    @State private var kind: SpaceRoute.Kind
    @State private var typed: String
    @State private var chosen: UUID?
    @State private var apps: (running: [SpaceRoutes.App], installed: [SpaceRoutes.App]) = ([], [])

    /// The app menu's last line, which asks for a bundle id instead.
    private static let other = "\u{0}other"

    init(choices: [(id: UUID, name: String)], editing: SpaceRoute?, done: @escaping (SpaceRoute?) -> Void) {
        self.choices = choices
        self.editing = editing
        self.done = done
        _kind = State(initialValue: editing?.kind ?? .site)
        _typed = State(initialValue: editing?.value ?? "")
        _chosen = State(initialValue: editing?.space)
    }

    private var space: UUID? { chosen ?? choices.first?.id }
    private var rule: SpaceRoute? {
        guard let value = SpaceRoutes.value(typed, as: kind), let space else { return nil }
        return SpaceRoute(kind, value, space: space)
    }

    var body: some View {
        HStack(spacing: 10) {
            PopUp("Kind of rule", shows: SpaceRoutes.name(of: kind), selection: Binding(get: { kind }, set: { picked in
                // A site typed reads as well as the start of an address or a
                // part of one; a bundle id doesn't, nor they as one.
                if (picked == .app) != (kind == .app) { typed = "" }
                kind = picked
            })) {
                ForEach([SpaceRoute.Kind.site, .contains, .starts, .app], id: \.self) {
                    Text(SpaceRoutes.name(of: $0)).tag($0)
                }
            }
            if kind == .app {
                appPicker
                Spacer(minLength: 0)
            } else {
                TextField(SpaceRoutes.placeholder(for: kind), text: $typed)
                    .textFieldStyle(.plain)
                    .font(.system(size: 12.5))
                    .foregroundStyle(Palette.ink)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(Palette.wash, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    .onSubmit(finish)
            }
            PopUp("Space", shows: choices.first { $0.id == space }?.name ?? "Space",
                    selection: Binding(get: { space }, set: { chosen = $0 })) {
                ForEach(choices, id: \.id) { Text($0.name).tag(Optional($0.id)) }
            }
            if editing != nil { Pill("Cancel") { done(nil) } }
            Pill(editing == nil ? "Add" : "Save", action: finish)
                .disabled(rule == nil)
                .opacity(rule == nil ? 0.5 : 1)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 9)
        .onAppear { if kind == .app { apps = SpaceRoutes.apps() } }
        .onChange(of: kind) { _, kind in
            if kind == .app, apps.running.isEmpty, apps.installed.isEmpty { apps = SpaceRoutes.apps() }
        }
    }

    /// The apps running first, then the others on this Mac, and Other… to
    /// type a bundle id that is in neither.
    private var appPicker: some View {
        let listed = apps.running + apps.installed
        let shows = typed.isEmpty ? "Choose App" : listed.first { $0.id == typed }?.name ?? SpaceRoutes.appName(typed) ?? typed
        return PopUp("App", shows: shows, selection: Binding(get: { typed }, set: { picked in
            guard picked == Self.other else { typed = picked; return }
            Ask.name("Links From an App", detail: "The app's bundle identifier, such as com.apple.mail.",
                     placeholder: SpaceRoutes.placeholder(for: .app), initial: typed, confirm: "Use") { typed = $0 }
        })) {
            if !typed.isEmpty, !listed.contains(where: { $0.id == typed }) {
                Text(shows).tag(typed)
                Divider()
            }
            ForEach(apps.running, id: \.id) { Text($0.name).tag($0.id) }
            if !apps.running.isEmpty { Divider() }
            ForEach(apps.installed, id: \.id) { Text($0.name).tag($0.id) }
            if !listed.isEmpty { Divider() }
            Text("Other…").tag(Self.other)
        }
    }

    private func finish() {
        guard let rule else { return }
        done(rule)
        if editing == nil { typed = "" }
    }
}
