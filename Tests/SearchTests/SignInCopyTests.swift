import AppKit
import SwiftUI
import WebKit
import XCTest
@testable import Search

/// A new space that starts with a copy of the sign-ins you have
/// (SignInCopy.swift): what is copied and from where, what the card says of
/// it, and that nothing it can't bring stands in the way of the space.
@MainActor
final class SignInCopyTests: XCTestCase {
    override class func setUp() {
        TestWorld.enter()
        super.setUp()
    }

    /// Plainly made up, all of it on hosts nobody has.
    private func cookie(_ name: String, _ value: String = "fake", on domain: String = ".copies.example", path: String = "/",
                        expires: Date? = nil, partition: String? = nil) -> HTTPCookie {
        var properties: [HTTPCookiePropertyKey: Any] = [.name: name, .value: value, .domain: domain, .path: path,
                                                        HTTPCookiePropertyKey("HttpOnly"): "TRUE"]
        if let expires { properties[.expires] = expires }
        if let partition { properties[HTTPCookiePropertyKey("StoragePartition")] = partition }
        return HTTPCookie(properties: properties)!
    }

    // MARK: - what is copied

    func testLastingAndSessionCookiesAreCopiedButNotAPartitionedOrADeadOne() {
        let now = Date()
        let all = [cookie("lasting", expires: now.addingTimeInterval(3600)), cookie("session"),
                   cookie("framed", partition: "site.example"), cookie("over", expires: now.addingTimeInterval(-1))]
        XCTAssertEqual(SignInCopy.cookies(of: all, at: now).map(\.name), ["lasting", "session"])
    }

    func testACopyArrivedOnceAnyOfItIsThere() {
        let wanted = [cookie("a"), cookie("b")]
        XCTAssertTrue(SignInCopy.arrived(wanted, in: [cookie("b"), cookie("other")]), "a cookie refused alone is no failure")
        XCTAssertFalse(SignInCopy.arrived(wanted, in: []))
        XCTAssertFalse(SignInCopy.arrived(wanted, in: [cookie("a", on: ".elsewhere.example")]), "another site's of the same name")
        XCTAssertTrue(SignInCopy.arrived([], in: []), "nothing to copy is nothing that failed")
    }

    /// The sites you have used are told as used in the new store, for
    /// tracking prevention to leave their sign-ins be; one that was only
    /// framed in others stays a tracker there too.
    func testOnlySitesYouHaveBeenToCountAsUsed() {
        let sites = SignInCopy.sites(of: [cookie("a", on: ".shop.example"), cookie("b", on: "account.shop.example"),
                                          cookie("c", on: ".ads.example")])
        XCTAssertEqual(sites, ["shop.example", "ads.example"])
        XCTAssertEqual(SignInCopy.used(sites, been: ["account.shop.example", "news.example"]), ["shop.example"])
    }

    func testAnOldVisitDoesNotCountAsUsing() {
        let history = History(file: "history-copies-\(UUID().uuidString).json")
        defer { history.retire() }
        let now = Date()
        history.record(URL(string: "https://www.shop.example/basket")!, title: "Basket", at: now)
        history.record(URL(string: "https://old.example/")!, title: "Old", at: now.addingTimeInterval(-40 * 86400))
        XCTAssertEqual(history.hosts(since: now.addingTimeInterval(-SignInCopy.remembers)), ["shop.example"])
    }

    // MARK: - what the card says

    func testTheCardSaysMostSitesAndNamesTheSpaceWhereItCouldBeMistaken() {
        let home = Space(id: UUID(), name: "Kundeoppfølging og regnskap", colour: 0, sharesSignIns: true)
        let apart = Space(id: UUID(), name: "Apart", colour: 0, sharesSignIns: false)
        let owns: (UUID) -> Bool = { $0 == apart.id }
        XCTAssertNil(SignInCopy.home(among: [home], owns: owns))
        XCTAssertEqual(SignInCopy.home(among: [apart, home], owns: owns), home.name, "never the one with sign-ins of its own")
        XCTAssertNil(SignInCopy.home(among: [apart], owns: owns))
        let copied = SignInStart.copied.saying(home: home.name)
        XCTAssertTrue(copied.contains("“\(home.name)”"), copied)
        for words in [copied, SignInStart.copied.saying()] {
            XCTAssertTrue(words.contains("most sites"), words)
            XCTAssertTrue(words.contains("Signing out in one leaves the other"), words)
        }
    }

    /// What a space has of its own and what stays its profile's, said where
    /// one is made (#1958), and true: the two go by the same question.
    func testWhatIsSaidOfASpaceAndAProfileIsSo() {
        for start in [SignInStart.copied, .fresh] {
            let words = start.saying()
            XCTAssertTrue(words.contains("Its own sign-ins and history"), words)
            XCTAssertTrue(words.contains("Bookmarks and extensions stay shared"), words)
        }
        XCTAssertFalse(SignInStart.shared.saying().contains("history"))
        XCTAssertTrue(Ask.newSpace().detail?.contains(SignInStart.stillShared) == true)
        XCTAssertTrue(ProfileMenu.about(ownWindow: true).contains("in a window of its own"))
        XCTAssertFalse(ProfileMenu.about(ownWindow: false).contains("window"))

        let was = Spaces.read()
        defer { Spaces.write(was) }
        let apart = Space(id: UUID(), name: "Apart", colour: 0, sharesSignIns: false)
        let with = Space(id: UUID(), name: "With", colour: 0, sharesSignIns: true)
        Spaces.write(was + [apart, with])
        XCTAssertFalse(Spaces.history(for: apart.id) === Profiles.history(Profile.personalID))
        XCTAssertTrue(Spaces.history(for: with.id) === Profiles.history(Profile.personalID))
        let browser = Browser(record: WindowRecord(space: apart.id))
        defer { browser.closeAll() }
        XCTAssertTrue(browser.bookmarks === Profiles.bookmarks(Profile.personalID))
    }

    /// Asked while the tabs are out of sight: one menu, the sharing one first.
    func testTheSheetOffersTheSameThree() {
        let question = Ask.newSpace()
        XCTAssertEqual(question.choice?.options.count, 3)
        XCTAssertEqual(Ask.signIns(picked: question), .shared)
        for (n, start) in [SignInStart.shared, .copied, .fresh].enumerated() {
            question.choice?.picked = n
            XCTAssertEqual(Ask.signIns(picked: question), start)
        }
    }

    // MARK: - how wide it is

    /// Three choices where there were two: the bar's row still fits what the
    /// bar keeps for it, and gives of the name's field where it is short.
    func testTheBarsRowFitsItsRoom() {
        let browser = Browser(record: WindowRecord())
        defer { browser.closeAll() }
        func width(_ room: CGFloat) -> CGFloat {
            NSHostingView(rootView: NewSpaceCard(browser: browser, inline: true, room: room).fixedSize()).fittingSize.width
        }
        XCTAssertLessThanOrEqual(width(1000), NewSpaceCard.wide)
        XCTAssertLessThanOrEqual(width(560), 560)
        // What the row was with two choices, however short the room.
        XCTAssertLessThanOrEqual(width(300), 530)
        XCTAssertEqual(NewSpaceCard.field(in: 1000), 170)
        XCTAssertEqual(NewSpaceCard.field(in: 0), 100)
    }

    /// Three even shares of the card's narrowest, which the row of colours
    /// holds it to however far the column is pulled in.
    func testNoneOfTheCardsWordsIsCut() {
        let least = CGFloat(Spaces.colours.count) * 22 + CGFloat(Spaces.colours.count - 1) * 8
        let share = (least - 2 * 2 - 2 * 2) / 3 - 2 * 4
        let font = NSFont.systemFont(ofSize: 13, weight: .medium)
        for start in SignInStart.allCases {
            XCTAssertLessThanOrEqual((start.name as NSString).size(withAttributes: [.font: font]).width, share, start.name)
        }
    }

    // MARK: - between two real stores

    private func ours(_ store: WKWebsiteDataStore) async -> [String: String] {
        let all = await store.httpCookieStore.allCookies().filter { $0.domain.hasSuffix("copies.example") }
        return Dictionary(all.map { ($0.name, $0.value) }, uniquingKeysWith: { a, _ in a })
    }

    private func until(_ seconds: TimeInterval = 15, _ done: () async -> Bool) async -> Bool {
        let end = Date().addingTimeInterval(seconds)
        while Date() < end {
            if await done() { return true }
            try? await Task.sleep(for: .milliseconds(50))
        }
        return await done()
    }

    /// The whole of it: from the profile's store and not from the space on
    /// screen, there before a page of the new space loads, in the file for
    /// the next launch, and nothing in common afterwards.
    func testANewSpaceStartsWithTheProfilesSignInsAndNotTheOnesOnScreen() async throws {
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.prohibited)
        Store.network()
        let browser = Browser(record: WindowRecord())
        let oldUsesSpaces = browser.prefs.usesSpaces
        browser.prefs.usesSpaces = true
        let shared = Profiles.store(browser.profileID).httpCookieStore
        let later = Date().addingTimeInterval(86400)
        let mine = [cookie("lasting", "fake-home", expires: later), cookie("session", "fake-home")]
        for one in mine { await shared.setCookie(one) }

        // One with sign-ins of its own is on screen as the next is made.
        browser.addSpace(named: "Apart", signIns: .fresh)
        let apart = browser.spaceID
        await Spaces.store(for: apart).httpCookieStore.setCookie(cookie("lasting", "fake-apart", expires: later))

        browser.addSpace(named: "Copy", signIns: .copied)
        let copy = browser.spaceID
        XCTAssertNotEqual(copy, apart)
        XCTAssertTrue(Spaces.ownsStore(copy))
        XCTAssertEqual(browser.space.sharesSignIns, false, "kept as any space with its own sign-ins")
        let store = Spaces.store(for: copy)
        XCTAssertTrue(SessionCookies.gate.busy(SessionCookies.key(store)), "its pages wait from the step it was made in")

        // As a page's own load waits.
        await withCheckedContinuation { go in SessionCookies.beforeLoad(in: store) { go.resume() } }
        let there = await until { await ours(store) == ["lasting": "fake-home", "session": "fake-home"] }
        XCTAssertTrue(there, "the profile's sign-ins, not those of the space on screen")
        let settled = await until { !SessionCookies.gate.busy(SessionCookies.key(store)) }
        XCTAssertTrue(settled)

        let file = SessionCookies.file(SessionCookies.key(store))
        let kept = await until {
            (try? JSONDecoder().decode(SavedCookies.self, from: Data(contentsOf: file)))?.cookies.map(\.name) == ["session"]
        }
        XCTAssertTrue(kept, "the session cookie is kept for the next launch, and only that one")

        // Signed out there: the profile's spaces are as they were.
        for one in await store.httpCookieStore.allCookies() { await store.httpCookieStore.deleteCookie(one) }
        let left = await ours(Profiles.store(browser.profileID))
        XCTAssertEqual(left.keys.sorted(), ["lasting", "session"])

        for one in mine { await shared.deleteCookie(one) }
        browser.deleteSpace(copy)
        browser.deleteSpace(apart)
        browser.closeAll()
        browser.prefs.usesSpaces = oldUsesSpaces
    }

    /// "Sign out of everything", or the space deleted, while the copy is on
    /// its way: none of it goes in after.
    func testNothingIsCopiedIntoAStoreForgottenMeanwhile() async throws {
        Store.network()
        let from = Store.websites, to = WKWebsiteDataStore(forIdentifier: UUID())
        SessionCookies.keep(from)
        SessionCookies.keep(to)
        let one = cookie("late", expires: Date().addingTimeInterval(3600))
        await from.httpCookieStore.setCookie(one)
        var said: SessionCookies.Copied?
        SessionCookies.copy(from: from, to: to) { said = $0 }
        SessionCookies.forget(to)
        let answered = await until { said != nil }
        XCTAssertTrue(answered)
        XCTAssertEqual(said, .stopped, "and nothing is said of it")
        let there = await ours(to)
        XCTAssertTrue(there.isEmpty, "\(there.keys)")
        await from.httpCookieStore.deleteCookie(one)
        SessionCookies.forget(identifier: try XCTUnwrap(to.identifier))
    }

    /// A private window's store is none that stays: nothing is ever read from
    /// it, and the pages of the other wait for nothing.
    func testAPrivateStoreIsNeverCopiedFrom() async {
        Store.network()
        let to = WKWebsiteDataStore(forIdentifier: UUID())
        SessionCookies.keep(to)
        var said: SessionCookies.Copied?
        SessionCookies.copy(from: .nonPersistent(), to: to) { said = $0 }
        XCTAssertEqual(said, .failed)
        XCTAssertFalse(SessionCookies.gate.busy(SessionCookies.key(to)))
        if let id = to.identifier { SessionCookies.forget(identifier: id) }
    }
}
