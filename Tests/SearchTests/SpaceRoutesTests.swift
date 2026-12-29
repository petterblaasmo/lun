import XCTest
@testable import Search

/// Send links to a space (SpaceRoutes.swift): what a rule's site is, which
/// rule an address meets, and that nothing is sent while it is off, with
/// spaces off, or to a space that has gone. Then the other kinds of rule,
/// the order they are tried in, and the offer a moved tab makes.
@MainActor
final class SpaceRoutesTests: XCTestCase {
    override class func setUp() {
        TestWorld.enter()
        super.setUp()
    }

    private let work = Space(id: UUID(), name: "Work", colour: 0)
    private let home = Space(id: UUID(), name: "Home", colour: 0)
    private var spaces: [UUID: Space] { [work.id: work, home.id: home] }

    private func url(_ text: String) -> URL { URL(string: text)! }

    func testSitesAsTyped() {
        XCTAssertEqual(SpaceRoutes.site("notion.so"), "notion.so")
        XCTAssertEqual(SpaceRoutes.site("  https://www.Notion.so/page?x=1 "), "notion.so")
        XCTAssertEqual(SpaceRoutes.site("*.notion.so"), "notion.so")
        XCTAssertEqual(SpaceRoutes.site("Docs.Google.com."), "docs.google.com")
        XCTAssertEqual(SpaceRoutes.site("localhost:3000"), "localhost")
        XCTAssertEqual(SpaceRoutes.site("127.0.0.1"), "127.0.0.1")
        XCTAssertEqual(SpaceRoutes.site("www.com"), "www.com", "www. is only dropped before a domain")
        for nothing in ["", "   ", "notion", "a..b", "not a site", "https://"] {
            XCTAssertNil(SpaceRoutes.site(nothing), nothing)
        }
    }

    func testSiteOfAnAddressIsWebOnly() {
        XCTAssertEqual(SpaceRoutes.site(of: url("https://www.figma.com/file/1")), "figma.com")
        XCTAssertNil(SpaceRoutes.site(of: url("mailto:me@figma.com")))
        XCTAssertNil(SpaceRoutes.site(of: url("file:///tmp/a.html")))
        XCTAssertNil(SpaceRoutes.site(of: url("search://settings")))
    }

    func testSubdomainsMatchAndTheMostSpecificWins() {
        let routes = [SpaceRoute(site: "google.com", space: home.id), SpaceRoute(site: "docs.google.com", space: work.id)]
        XCTAssertEqual(SpaceRoutes.match(url("https://google.com/"), in: routes)?.space, home.id)
        XCTAssertEqual(SpaceRoutes.match(url("https://mail.google.com/x"), in: routes)?.space, home.id)
        XCTAssertEqual(SpaceRoutes.match(url("https://docs.google.com/d/1"), in: routes)?.space, work.id)
        XCTAssertEqual(SpaceRoutes.match(url("http://a.docs.google.com:8080/"), in: routes)?.space, work.id)
        XCTAssertEqual(SpaceRoutes.match(url("https://www.google.com/"), in: routes)?.space, home.id)
        XCTAssertNil(SpaceRoutes.match(url("https://notgoogle.com/"), in: routes), "a suffix is not a subdomain")
        XCTAssertNil(SpaceRoutes.match(url("https://google.com.evil.example/"), in: routes))
        XCTAssertNil(SpaceRoutes.match(url("ftp://google.com/"), in: routes))
    }

    func testSafeLinksAreMetByWhereTheyGo() {
        let teams = "https://statics.teams.cdn.office.net/evergreen-assets/safelinks/1/atp-safelinks.html?url="
        let outlook = "https://nam02.safelinks.protection.outlook.com/?data=05&reserved=0&url="
        let inside = "https%3A%2F%2Fteams.microsoft.com%2Fl%2Fmeetup-join%2F19%3Fa%3D1%26b%3D2&locale=en-us"
        let routes = [SpaceRoute(site: "teams.microsoft.com", space: work.id)]
        XCTAssertEqual(SpaceRoutes.unwrapped(url(teams + inside)), url("https://teams.microsoft.com/l/meetup-join/19?a=1&b=2"))
        for wrapper in [teams, outlook, "https://safelinks.protection.outlook.com/?url="] {
            XCTAssertEqual(SpaceRoutes.match(url(wrapper + inside), in: routes)?.space, work.id, wrapper)
        }
        let twice = teams + (outlook + inside).addingPercentEncoding(withAllowedCharacters: .alphanumerics)!
        XCTAssertEqual(SpaceRoutes.match(url(twice), in: routes)?.space, work.id, "one wrapped in the other")

        // A rule for the wrapper itself still works, after one for the target.
        let both = routes + [SpaceRoute(site: "statics.teams.cdn.office.net", space: home.id)]
        XCTAssertEqual(SpaceRoutes.match(url(teams + inside), in: both)?.space, work.id)
        XCTAssertEqual(SpaceRoutes.match(url(teams + "https%3A%2F%2Fother.example%2F"), in: both)?.space, home.id)
    }

    func testOnlySafeLinksToWebPagesAreUnwrapped() {
        for text in [
            "https://safelinks.protection.outlook.com/?url=javascript%3Aalert(1)",
            "https://safelinks.protection.outlook.com/?url=file%3A%2F%2F%2Fetc%2Fhosts",
            "https://safelinks.protection.outlook.com/?url=search%3A%2F%2Fsettings",
            "https://safelinks.protection.outlook.com/?url=",
            "https://safelinks.protection.outlook.com/",
            "https://statics.teams.cdn.office.net/other.html?url=https%3A%2F%2Ffigma.com",
            "https://notsafelinks.protection.outlook.com/?url=https%3A%2F%2Ffigma.com",
            "https://safelinks.protection.outlook.com.evil.example/?url=https%3A%2F%2Ffigma.com",
            "https://example.com/?url=https%3A%2F%2Ffigma.com",
        ] {
            XCTAssertNil(SpaceRoutes.unwrapped(url(text)), text)
        }
    }

    func testLocalHostsMatchExactly() {
        let routes = [SpaceRoute(site: "localhost", space: work.id), SpaceRoute(site: "127.0.0.1", space: home.id)]
        XCTAssertEqual(SpaceRoutes.match(url("http://localhost:5173/"), in: routes)?.space, work.id)
        XCTAssertEqual(SpaceRoutes.match(url("http://127.0.0.1:8000/"), in: routes)?.space, home.id)
        XCTAssertNil(SpaceRoutes.match(url("http://[::1]:8000/"), in: routes))
    }

    func testOffSpacesOffAndGoneSpacesSendNothing() {
        let routes = [SpaceRoute(site: "figma.com", space: work.id), SpaceRoute(site: "gone.example", space: UUID())]
        let link = url("https://www.figma.com/file/1")
        XCTAssertEqual(SpaceRoutes.space(for: link, routes: routes, on: true, spaces: spaces), work)
        XCTAssertNil(SpaceRoutes.space(for: link, routes: routes, on: false, spaces: spaces))
        XCTAssertNil(SpaceRoutes.space(for: url("https://gone.example/"), routes: routes, on: true, spaces: spaces),
                     "a rule whose space has gone is passed over")
        XCTAssertNil(SpaceRoutes.space(for: url("https://other.example/"), routes: routes, on: true, spaces: spaces))
    }

    func testEverythingElseFromOtherAppsGoesToTheChosenSpace() {
        let routes = [SpaceRoute(site: "figma.com", space: work.id)]
        func outside(_ text: String, other: UUID?, on: Bool = true) -> Space? {
            SpaceRoutes.space(forOutside: url(text), routes: routes, other: other, on: on, spaces: spaces)
        }
        XCTAssertEqual(outside("https://figma.com/file/1", other: home.id), work, "a rule still wins")
        XCTAssertEqual(outside("https://example.com/", other: home.id), home)
        XCTAssertNil(outside("https://example.com/", other: nil), "none chosen: the current space, as before")
        XCTAssertNil(outside("https://example.com/", other: home.id, on: false))
        XCTAssertNil(outside("https://example.com/", other: UUID()), "a space that has gone is passed over")
        XCTAssertNil(outside("mailto:me@example.com", other: home.id), "web links only")
        XCTAssertNil(SpaceRoutes.space(for: url("https://example.com/"), routes: routes, on: true, spaces: spaces),
                     "a page's new-tab links with no rule stay in its space")
    }

    func testKeptAsPlainSettings() {
        let route = SpaceRoute(site: "figma.com", space: work.id)
        XCTAssertEqual(SpaceRoute(plist: route.plist), route)
        XCTAssertNil(SpaceRoute(plist: ["site": "figma.com"]))
        XCTAssertNil(SpaceRoute(plist: ["site": "not a site", "space": work.id.uuidString]))
        XCTAssertNil(SpaceRoute(plist: "figma.com"))
    }

    func testOffByDefaultFindableAndKeptBetweenRuns() {
        let keys = [SpaceRoutes.key, SpaceRoutes.rulesKey, SpaceRoutes.otherKey]
        let saved = keys.map { ($0, Store.settings.object(forKey: $0)) }
        defer { for (key, value) in saved { Store.settings.set(value, forKey: key) } }
        keys.forEach(Store.settings.removeObject(forKey:))
        let prefs = Preferences()
        XCTAssertFalse(prefs.sendsLinksToSpaces)
        XCTAssertTrue(prefs.spaceRoutes.isEmpty)
        prefs.spaceRoutes = [SpaceRoute(site: "figma.com", space: work.id)]
        XCTAssertEqual(Preferences().spaceRoutes, prefs.spaceRoutes)
        XCTAssertNil(prefs.spaceForOtherLinks)
        prefs.spaceForOtherLinks = home.id
        XCTAssertEqual(Preferences().spaceForOtherLinks, home.id)
        for words in ["send links", "air traffic control", "open in space", "routing", "default space", "everything else"] {
            XCTAssertTrue(SettingsIndex.find(words).contains { $0.id == "spaces.links" }, words)
        }
        XCTAssertEqual(SettingsIndex.item("spaces.links")?.page, .tabs)
        XCTAssertEqual(SettingsIndex.item("spaces.links")?.parent, "spaces")
    }

    // MARK: - kinds of rule

    func testValuesAsTypedForEachKind() {
        XCTAssertEqual(SpaceRoutes.value(" https://www.GitHub.com/Acme?tab=1 ", as: .starts), "github.com/acme")
        XCTAssertEqual(SpaceRoutes.value("github.com", as: .starts), "github.com")
        XCTAssertNil(SpaceRoutes.value("ftp://github.com/acme", as: .starts))
        XCTAssertNil(SpaceRoutes.value("not an address", as: .starts))
        XCTAssertEqual(SpaceRoutes.value(" GitHub ", as: .contains), "github")
        XCTAssertNil(SpaceRoutes.value("git hub", as: .contains))
        XCTAssertNil(SpaceRoutes.value("github.com/acme", as: .contains), "a part of a host, not of a path")
        XCTAssertEqual(SpaceRoutes.value(" com.tinyspeck.slackmacgap ", as: .app), "com.tinyspeck.slackmacgap")
        XCTAssertEqual(SpaceRoutes.value("com.Apple.mail", as: .app), "com.Apple.mail", "kept as the app gives it")
        for nothing in ["", "com.apple mail", ".com.apple", "com.apple.", "com/apple"] {
            XCTAssertNil(SpaceRoutes.value(nothing, as: .app), nothing)
        }
        XCTAssertEqual(SpaceRoutes.value("*.Notion.so", as: .site), "notion.so")
    }

    func testEachKindMeetsWhatItSays() {
        let starts = [SpaceRoute(.starts, "github.com/acme", space: work.id)]
        XCTAssertEqual(SpaceRoutes.match(url("https://www.github.com/Acme/app/pull/1"), in: starts)?.space, work.id)
        XCTAssertNil(SpaceRoutes.match(url("https://github.com/other/acme"), in: starts))
        XCTAssertNil(SpaceRoutes.match(url("https://gist.github.com/acme"), in: starts), "the host is as written")
        let contains = [SpaceRoute(.contains, "github", space: work.id)]
        XCTAssertEqual(SpaceRoutes.match(url("https://gist.github.com/x"), in: contains)?.space, work.id)
        XCTAssertEqual(SpaceRoutes.match(url("https://mygithubpages.example/"), in: contains)?.space, work.id)
        XCTAssertNil(SpaceRoutes.match(url("https://example.com/github"), in: contains), "the host, not the path")
        let app = [SpaceRoute(.app, "com.tinyspeck.slackmacgap", space: work.id)]
        XCTAssertEqual(SpaceRoutes.match(url("https://example.com/"), from: "com.tinyspeck.slackmacgap", in: app)?.space, work.id)
        XCTAssertEqual(SpaceRoutes.match(url("https://example.com/"), from: "COM.tinyspeck.SlackMacGap", in: app)?.space, work.id)
        XCTAssertNil(SpaceRoutes.match(url("https://example.com/"), from: "com.apple.mail", in: app))
        XCTAssertNil(SpaceRoutes.match(url("https://example.com/"), in: app), "no app said, no app rule")
        XCTAssertNil(SpaceRoutes.match(url("mailto:me@example.com"), from: "com.tinyspeck.slackmacgap", in: app),
                     "web links only, whatever the app")
    }

    /// From app, then Starts with, then Contains, then Site, whatever order
    /// they are listed in; within a kind the longest; on a tie the first.
    func testPrecedence() {
        let third = Space(id: UUID(), name: "Third", colour: 0)
        let fourth = Space(id: UUID(), name: "Fourth", colour: 0)
        let routes = [
            SpaceRoute(site: "github.com", space: home.id),
            SpaceRoute(.contains, "git", space: third.id),
            SpaceRoute(.starts, "github.com/acme", space: work.id),
            SpaceRoute(.app, "com.tinyspeck.slackmacgap", space: fourth.id),
        ]
        func sent(_ text: String, from app: String? = nil, in list: [SpaceRoute] = routes) -> UUID? {
            SpaceRoutes.match(url(text), from: app, in: list)?.space
        }
        XCTAssertEqual(sent("https://github.com/acme/x", from: "com.tinyspeck.slackmacgap"), fourth.id, "the app first")
        XCTAssertEqual(sent("https://github.com/acme/x", from: "com.apple.mail"), work.id, "then the start")
        XCTAssertEqual(sent("https://github.com/other"), third.id, "then a part of the host")
        XCTAssertEqual(sent("https://github.com/other", in: routes.reversed()), third.id, "in any order listed")
        XCTAssertEqual(sent("https://github.com/acme", in: routes.filter { $0.kind == .site }), home.id, "a site last")
        let starts = [SpaceRoute(.starts, "github.com", space: home.id), SpaceRoute(.starts, "github.com/acme", space: work.id)]
        XCTAssertEqual(sent("https://github.com/acme/x", in: starts), work.id, "the longest start")
        XCTAssertEqual(sent("https://github.com/acme/x", in: starts.reversed()), work.id)
        let tie = [SpaceRoute(.contains, "git", space: home.id), SpaceRoute(.contains, "hub", space: work.id)]
        XCTAssertEqual(sent("https://github.com/", in: tie), home.id, "as long: the first listed")
        XCTAssertEqual(sent("https://github.com/", in: tie.reversed()), work.id)
        XCTAssertEqual(SpaceRoutes.listed(routes).map(\.kind), [.app, .starts, .contains, .site], "listed as tried")
    }

    func testARuleWhoseSpaceHasGoneIsPassedOverForTheNext() {
        let routes = [SpaceRoute(.starts, "github.com/acme", space: UUID()), SpaceRoute(site: "github.com", space: home.id)]
        XCTAssertEqual(SpaceRoutes.space(for: url("https://github.com/acme"), routes: routes, on: true, spaces: spaces), home)
    }

    /// From app rules meet only links another app handed over: a page's
    /// new-tab links say no app.
    func testFromAppRoutesLinksFromThatAppOnly() {
        let routes = [SpaceRoute(.app, "com.tinyspeck.slackmacgap", space: work.id), SpaceRoute(site: "figma.com", space: home.id)]
        func outside(_ text: String, from app: String?, other: UUID? = nil, on: Bool = true) -> Space? {
            SpaceRoutes.space(forOutside: url(text), from: app, routes: routes, other: other, on: on, spaces: spaces)
        }
        XCTAssertEqual(outside("https://example.com/", from: "com.tinyspeck.slackmacgap"), work)
        XCTAssertEqual(outside("https://figma.com/file/1", from: "com.tinyspeck.slackmacgap"), work, "the app over the site")
        XCTAssertEqual(outside("https://figma.com/file/1", from: "com.apple.mail"), home)
        XCTAssertNil(outside("https://example.com/", from: "com.apple.mail"))
        XCTAssertEqual(outside("https://example.com/", from: "com.apple.mail", other: home.id), home, "then everything else")
        XCTAssertNil(outside("https://example.com/", from: "com.tinyspeck.slackmacgap", on: false))
        XCTAssertNil(SpaceRoutes.space(for: url("https://example.com/"), routes: routes, on: true, spaces: spaces),
                     "a page's own links name no app")
    }

    func testOldEntriesStillLoadAndNewKindsRoundTrip() {
        let old: [String: String] = ["site": "Figma.com", "space": work.id.uuidString]
        XCTAssertEqual(SpaceRoute(plist: old), SpaceRoute(site: "figma.com", space: work.id), "a rule from before the kinds")
        XCTAssertEqual(SpaceRoute(site: "figma.com", space: work.id).plist, ["site": "figma.com", "space": work.id.uuidString],
                       "a site rule is written as it always was")
        for route in [SpaceRoute(.app, "com.apple.mail", space: work.id), SpaceRoute(.starts, "github.com/acme", space: home.id),
                      SpaceRoute(.contains, "github", space: home.id)] {
            XCTAssertNil(route.plist["site"], "no site for an older build to misread")
            XCTAssertEqual(SpaceRoute(plist: route.plist), route)
        }
        XCTAssertNil(SpaceRoute(plist: ["kind": "later", "value": "x", "space": work.id.uuidString]), "a kind from a later build")
        XCTAssertNil(SpaceRoute(plist: ["kind": "contains", "value": "not a part", "space": work.id.uuidString]))
        XCTAssertNil(SpaceRoute(plist: ["kind": "app", "value": "com.apple.mail"]))
        let keys = [SpaceRoutes.rulesKey]
        let saved = keys.map { ($0, Store.settings.object(forKey: $0)) }
        defer { for (key, value) in saved { Store.settings.set(value, forKey: key) } }
        Store.settings.set([old, ["kind": "starts", "value": "github.com/acme", "space": home.id.uuidString]], forKey: SpaceRoutes.rulesKey)
        XCTAssertEqual(Preferences().spaceRoutes, [SpaceRoute(site: "figma.com", space: work.id),
                                                   SpaceRoute(.starts, "github.com/acme", space: home.id)])
    }

    /// Changed in place: the rule keeps its place, and one thing has one rule.
    func testPuttingAndChangingInPlace() {
        let a = SpaceRoute(site: "figma.com", space: work.id)
        let b = SpaceRoute(.contains, "github", space: home.id)
        let c = SpaceRoute(.app, "com.apple.mail", space: work.id)
        XCTAssertEqual(SpaceRoutes.putting(c, in: [a, b]), [a, b, c])
        let moved = SpaceRoute(site: "figma.com", space: home.id)
        XCTAssertEqual(SpaceRoutes.putting(moved, in: [a, b]), [moved, b], "a site's rule replaced, not doubled")
        let changed = SpaceRoute(.starts, "github.com/acme", space: work.id)
        XCTAssertEqual(SpaceRoutes.putting(changed, replacing: b.id, in: [a, b, c]), [a, changed, c], "another kind, same place")
        XCTAssertEqual(SpaceRoutes.putting(SpaceRoute(site: "figma.com", space: home.id), replacing: b.id, in: [a, b, c]),
                       [SpaceRoute(site: "figma.com", space: home.id), c],
                       "changed into one there already is: the two are one")
        XCTAssertEqual(SpaceRoutes.putting(SpaceRoute(.app, "COM.APPLE.MAIL", space: home.id), in: [c]).count, 1,
                       "a bundle id in any case is the same app")
    }

    // MARK: - the offer after a move

    func testTheOfferAfterAMove() {
        let routes = [SpaceRoute(site: "figma.com", space: work.id), SpaceRoute(.contains, "github", space: work.id)]
        func offer(_ moving: [(url: URL?, shy: Bool)], to space: UUID, declined: Set<String> = [], spaces on: Bool = true) -> String? {
            SpaceRoutes.offer(moving: moving, to: space, routes: routes, declined: declined, spaces: on)
        }
        XCTAssertEqual(offer([(url("https://www.notion.so/page"), false)], to: work.id), "notion.so")
        XCTAssertEqual(offer([(url("https://notion.so/a"), false), (url("https://notion.so/b"), false)], to: work.id), "notion.so",
                       "tabs of one site")
        XCTAssertNil(offer([(url("https://notion.so/a"), false), (url("https://linear.app/b"), false)], to: work.id),
                     "tabs of two sites")
        XCTAssertEqual(offer([(url("https://figma.com/file/1"), false)], to: home.id), "figma.com",
                       "a rule sends it elsewhere: this one would send it here instead")
        XCTAssertNil(offer([(url("https://figma.com/file/1"), false)], to: work.id), "a rule sends it there already")
        XCTAssertNil(offer([(url("https://gist.github.com/1"), false)], to: work.id), "another kind of rule does")
        XCTAssertNil(offer([(url("https://notion.so/"), true)], to: work.id), "a private tab")
        XCTAssertNil(offer([(url("https://notion.so/"), false), (url("https://notion.so/x"), true)], to: work.id))
        XCTAssertNil(offer([(url("search://settings"), false)], to: work.id), "a page of Search's own")
        XCTAssertNil(offer([(nil, false)], to: work.id), "a blank tab")
        XCTAssertNil(offer([(url("https://notion.so/"), false)], to: work.id, spaces: false), "spaces off")
        XCTAssertNil(offer([(url("https://notion.so/"), false)], to: work.id, declined: ["notion.so"]), "Not Now before")
        XCTAssertNil(offer([], to: work.id))
    }

    func testAddRuleTurnsSendingOnAndNotNowIsRemembered() {
        let browser = Browser(record: WindowRecord())
        defer { browser.closeAll() }
        let prefs = browser.prefs
        prefs.sendsLinksToSpaces = false
        prefs.spaceRoutes = [SpaceRoute(site: "notion.so", space: home.id)]
        prefs.declinedRuleSites = []

        browser.ruleOffer = RuleOffer(site: "notion.so", space: work.id, name: "Work")
        browser.answerRuleOffer(add: true)
        XCTAssertNil(browser.ruleOffer)
        XCTAssertEqual(prefs.spaceRoutes, [SpaceRoute(site: "notion.so", space: work.id)], "in place of the old rule")
        XCTAssertTrue(prefs.sendsLinksToSpaces)
        XCTAssertEqual(browser.announcement, "Send links to a space is on: notion.so opens in Work")

        browser.ruleOffer = RuleOffer(site: "linear.app", space: work.id, name: "Work")
        browser.answerRuleOffer(add: true)
        XCTAssertEqual(browser.announcement, "linear.app opens in Work from now on")

        browser.ruleOffer = RuleOffer(site: "figma.com", space: work.id, name: "Work")
        browser.answerRuleOffer(add: false)
        XCTAssertNil(browser.ruleOffer)
        XCTAssertFalse(prefs.spaceRoutes.contains { $0.value == "figma.com" })
        XCTAssertEqual(prefs.declinedRuleSites, ["figma.com"])
        XCTAssertEqual(Preferences().declinedRuleSites, ["figma.com"], "kept between runs")
        XCTAssertNil(SpaceRoutes.offer(moving: [(url("https://figma.com/"), false)], to: work.id, routes: prefs.spaceRoutes,
                                       declined: prefs.declinedRuleSites, spaces: true))
    }

    func testFindsTheNewKindsInSettings() {
        for words in ["from app", "starts with", "domain contains", "slack"] {
            XCTAssertTrue(SettingsIndex.find(words).contains { $0.id == "spaces.links" }, words)
        }
    }
}
