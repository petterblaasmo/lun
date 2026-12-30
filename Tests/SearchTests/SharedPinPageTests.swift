import AppKit
import WebKit
import XCTest
@testable import Search

/// A pin kept in every space keeps one page in a window (Browser.pinPages):
/// which spaces it goes between and which keep a page of their own, what
/// each space has in front and in a pair afterwards, and where the page
/// goes when the space that has it is deleted. Without a window on screen.
@MainActor
final class SharedPinPageTests: XCTestCase {
    override class func setUp() {
        TestWorld.enter()
        super.setUp()
    }

    private let home = URL(string: "about:blank#shared")!

    // MARK: - which spaces share the page

    func testThePageGoesWithYouBetweenSpacesSignedInTogether() throws {
        try withSharedPin { browser, pin in
            let first = browser.spaceID
            let second = addSpace("Second", to: browser)
            let web = pin.web

            browser.switchSpace(to: second.id)
            XCTAssertTrue(try tab(for: pin, in: browser) === pin, "The second space shows the first one's page")
            XCTAssertTrue(pin.built === web, "…the very same view, not one made again")
            let left = try XCTUnwrap(browser.parked[first]?.tabs.first { $0.pinID == pin.pinID })
            XCTAssertFalse(left === pin, "The first space keeps a tab for the pin")
            XCTAssertNil(left.built, "…with no page of its own")
            XCTAssertEqual(browser.sharedPinOwner, second.id)
            assertOneRowEach(browser)

            browser.switchSpace(to: first)
            XCTAssertTrue(try tab(for: pin, in: browser) === pin)
            XCTAssertTrue(pin.built === web)
            XCTAssertTrue(browser.parked[second.id]?.tabs.first { $0.pinID == pin.pinID } === left,
                          "The second space has its own tab back")
            XCTAssertEqual(browser.sharedPinOwner, first)
            assertOneRowEach(browser)
        }
    }

    func testASpaceWithItsOwnSignInsKeepsAPageOfItsOwn() throws {
        try withSharedPin { browser, pin in
            let first = browser.spaceID
            let apart = addSpace("Apart", to: browser, sharesSignIns: false)
            let second = addSpace("Second", to: browser)
            let web = pin.web
            XCTAssertTrue(browser.sharesPinPages(in: first))
            XCTAssertTrue(browser.sharesPinPages(in: second.id))
            XCTAssertFalse(browser.sharesPinPages(in: apart.id))

            browser.switchSpace(to: apart.id)
            let theirs = try tab(for: pin, in: browser)
            XCTAssertFalse(theirs === pin, "Its own tab for the pin")
            XCTAssertFalse(theirs.store === pin.store, "…in its own store")
            XCTAssertTrue(browser.parked[first]?.tabs.contains { $0 === pin } == true, "The page stayed where it was")
            XCTAssertTrue(pin.built === web, "…and runs on there")
            XCTAssertEqual(browser.sharedPinOwner, first)

            // On from there to a space signed in with the first: the page
            // comes from the first, past the one that keeps its own.
            browser.switchSpace(to: second.id)
            XCTAssertTrue(try tab(for: pin, in: browser) === pin)
            XCTAssertTrue(pin.built === web)
            XCTAssertTrue(browser.parked[apart.id]?.tabs.contains { $0 === theirs } == true)
            XCTAssertEqual(browser.sharedPinOwner, second.id)

            browser.switchSpace(to: apart.id)
            XCTAssertTrue(try tab(for: pin, in: browser) === theirs, "Back to its own, untouched")
            XCTAssertTrue(theirs.store === Spaces.store(for: apart.id))
            assertOneRowEach(browser)
        }
    }

    func testASpaceOfAnotherProfileNeverSharesThePage() throws {
        try withSharedPin { browser, _ in
            let other = Space(id: UUID(), name: "Work", colour: 1, sharesSignIns: true, profile: UUID())
            Spaces.known[other.id] = other
            defer { Spaces.known[other.id] = nil }
            XCTAssertFalse(browser.sharesPinPages(in: other.id), "Signed in with its own profile, not this window's")
            XCTAssertFalse(browser.sharesPinPages(in: UUID()), "Nor a space nobody knows")
        }
    }

    /// The spaces' say is not taken alone: a tab only takes the place of one
    /// in the same store, and a space with its own sign-ins keeps its tab
    /// even if that tab were found in the profile's store.
    func testThePageOnlyReplacesATabInItsOwnStore() throws {
        try withSharedPin { browser, pin in
            let first = browser.spaceID
            let second = addSpace("Second", to: browser)
            let apart = addSpace("Apart", to: browser, sharesSignIns: false)
            _ = pin.web

            // Signed in together by the list, but its tab is in another store.
            let stray = stand(in: Web.configuration(store: .nonPersistent()), for: pin, in: browser)
            browser.parked[second.id] = Parked(tabs: [stray], active: stray.id)
            browser.showAhead(second.id)
            XCTAssertTrue(browser.pageAhead === stray)
            browser.pageAhead = nil
            browser.switchSpace(to: second.id)
            XCTAssertTrue(browser.active === stray, "A tab in another store keeps its place")
            browser.switchSpace(to: first)
            XCTAssertTrue(browser.active === pin)

            // Apart by the list, but its tab is in the profile's store.
            let same = stand(in: Web.configuration(store: pin.store), for: pin, in: browser)
            XCTAssertTrue(same.store === pin.store)
            browser.parked[apart.id] = Parked(tabs: [same], active: same.id)
            browser.showAhead(apart.id)
            XCTAssertTrue(browser.pageAhead === same)
            browser.pageAhead = nil
            browser.switchSpace(to: apart.id)
            XCTAssertTrue(browser.active === same, "A space with its own sign-ins keeps its tab whatever its store")
            browser.switchSpace(to: first)
            XCTAssertTrue(browser.active === pin)
            assertOneRowEach(browser)
        }
    }

    // MARK: - what each space has in front

    /// #1959: the pin in front whose page comes along stays in front, a
    /// space never gone to included, and the swipe shows it ahead.
    func testThePinInFrontStaysInFront() throws {
        try withSharedPin { browser, pin in
            let first = browser.spaceID
            let second = addSpace("Second", to: browser)
            let third = addSpace("Third", to: browser)
            let web = pin.web
            XCTAssertTrue(browser.active === pin)

            browser.switchSpace(to: second.id)
            XCTAssertTrue(browser.active === pin, "Nothing of its own there: the pin, not an empty tab")
            XCTAssertFalse(browser.tabs.contains(where: \.isBlank), "…and none made beside it")
            XCTAssertEqual(browser.parked[first]?.active, browser.parked[first]?.tabs.first { $0.pinID == pin.pinID }?.id,
                           "The first space still has the pin in front, under its own tab for it")

            browser.parked[third.id] = browser.loadRow(third.id)
            browser.showAhead(third.id)
            XCTAssertTrue(browser.pageAhead === pin, "The page that comes along is the one shown ahead")
            browser.pageAhead = nil
            browser.switchSpace(to: third.id)
            XCTAssertTrue(browser.active === pin)
            browser.switchSpace(to: first)
            XCTAssertTrue(browser.active === pin, "The first space is back on the pin")
            XCTAssertTrue(pin.built === web)
            assertOneRowEach(browser)
        }
    }

    /// The space the pin came along to keeps its own tab: the pin going on
    /// from there, or back, doesn't take its place.
    func testASpaceKeepsItsOwnTabUnderAPinThatCameAlong() throws {
        try withSharedPin { browser, pin in
            let first = browser.spaceID
            let second = addSpace("Second", to: browser)
            _ = pin.web
            let loose = try open("loose", in: browser)
            browser.switchSpace(to: second.id)
            let own = try open("own", in: browser)

            browser.switchSpace(to: first)
            XCTAssertTrue(browser.active === loose)
            XCTAssertEqual(browser.arrivingRow(second.id).active, own.id, "From a loose tab a swipe draws its own tab")

            browser.select(pin)
            let ahead = browser.arrivingRow(second.id)
            XCTAssertEqual(ahead.tabs.first { $0.id == ahead.active }?.pinID, pin.pinID, "…and from the pin, the pin")
            browser.showAhead(second.id)
            XCTAssertTrue(browser.pageAhead === pin)
            browser.pageAhead = nil
            browser.switchSpace(to: second.id)
            XCTAssertTrue(browser.active === pin)
            XCTAssertEqual(browser.ownID, own.id)

            browser.switchSpace(to: first)
            XCTAssertTrue(browser.active === pin)
            XCTAssertEqual(browser.parked[second.id]?.active, own.id)
            browser.select(loose)
            browser.switchSpace(to: second.id)
            XCTAssertTrue(browser.active === own, "From a loose tab, on its own")

            // The first left on its loose tab; the pin picked here is this
            // space's own, and goes along to the first.
            browser.select(pin)
            XCTAssertEqual(browser.ownID, pin.id)
            browser.switchSpace(to: first)
            XCTAssertTrue(browser.active === pin)
            XCTAssertEqual(browser.ownID, loose.id)

            // Another tab picked, and the pin again: the space's own now.
            browser.select(loose)
            browser.select(pin)
            XCTAssertEqual(browser.ownID, pin.id)

            // Its own tab closed under the pin: the pin is what is left.
            browser.select(loose)
            browser.switchSpace(to: second.id)
            browser.select(own)
            browser.switchSpace(to: first)
            browser.select(pin)
            browser.switchSpace(to: second.id)
            browser.close(own)
            XCTAssertEqual(browser.ownID, pin.id)
            assertOneRowEach(browser)
        }
    }

    /// An empty tab waiting in the space (blankAhead) goes: under the pin
    /// it would be a New Tab row nobody asked for.
    func testAnEmptyTabWaitingMakesWay() throws {
        try withSharedPin { browser, pin in
            let first = browser.spaceID
            let second = addSpace("Second", to: browser)
            _ = pin.web
            let loose = try open("loose", in: browser)
            browser.parked[second.id] = browser.loadRow(second.id)
            browser.parked[second.id]?.active = nil
            browser.blankAhead(second.id)
            XCTAssertEqual(browser.parked[second.id]?.tabs.filter(\.isBlank).count, 1)

            browser.select(pin)
            XCTAssertFalse(browser.arrivingRow(second.id).tabs.contains(where: \.isBlank))
            browser.switchSpace(to: second.id)
            XCTAssertTrue(browser.active === pin)
            XCTAssertFalse(browser.tabs.contains(where: \.isBlank))

            browser.switchSpace(to: first)
            browser.blankAhead(second.id)
            XCTAssertEqual(browser.parked[second.id]?.tabs.contains(where: \.isBlank), false, "None made while the pin stays")
            browser.select(loose)
            browser.switchSpace(to: second.id)
            XCTAssertEqual(browser.active?.isBlank, true, "From a loose tab, on an empty one")
        }
    }

    /// Into a space just made or brought back: what is in it.
    func testASpaceGoneToForItselfOpensOnItsOwn() throws {
        try withSharedPin { browser, pin in
            let second = addSpace("Second", to: browser)
            _ = pin.web
            browser.switchSpace(to: second.id, keepsPin: false)
            XCTAssertEqual(browser.active?.isBlank, true)
            XCTAssertTrue(try tab(for: pin, in: browser) === pin, "…the page beside it")
        }
    }

    /// Quit on a pin that came along: the pin in front again, and the
    /// space's own tab marked. A build from before skips the mark and has
    /// the pin; one written there has none, and is read as it always was.
    func testTheSpacesOwnTabIsKeptInItsFile() throws {
        let page = URL(string: "https://shared-pin-page.invalid/")!
        try withSharedPin(at: page) { browser, pin in
            let first = browser.spaceID
            let second = addSpace("Second", to: browser)
            _ = pin.web
            browser.switchSpace(to: second.id)
            let own = try open("own", in: browser, at: URL(string: "https://own.invalid/")!)
            browser.switchSpace(to: first)
            browser.select(pin)
            browser.switchSpace(to: second.id)

            let row = try XCTUnwrap(browser.allRows()[second.id.uuidString])
            XCTAssertEqual(row.tabs[row.active].url, page.absoluteString)
            XCTAssertEqual(row.tabs.filter { $0.own == true }.map(\.url), ["https://own.invalid/"])
            let read = try JSONDecoder().decode(Session.Shape.self, from: JSONEncoder().encode(row))
            XCTAssertEqual(read.tabs.map(\.own), row.tabs.map(\.own))

            browser.switchSpace(to: first)
            let left = try XCTUnwrap(browser.allRows()[second.id.uuidString])
            XCTAssertEqual(left.tabs[left.active].url, "https://own.invalid/", "Left, the row has its own tab in front")
            XCTAssertFalse(left.tabs.contains { $0.own != nil }, "…and nothing marked")
            XCTAssertEqual(browser.parked[second.id]?.active, own.id)
        }
    }

    /// A pinned split every space shows stays in front whole.
    func testAPinnedPairInFrontStaysInFront() throws {
        try withSharedPin { browser, _ in
            let prefs = browser.prefs
            let saved = (prefs.splitView, prefs.favorites)
            defer { (prefs.splitView, prefs.favorites) = saved }
            prefs.splitView = true
            prefs.favorites = false
            let first = browser.spaceID
            let second = addSpace("Second", to: browser)
            let one = try open("one", in: browser)
            let two = try open("two", in: browser)
            browser.pair(two, with: one, onLeft: false)
            browser.pin(one)
            browser.shareEverywhere(two)
            _ = (one.web, two.web)
            browser.select(two)

            browser.switchSpace(to: second.id)
            XCTAssertTrue(browser.active === two, "The page focused stays focused")
            XCTAssertEqual(browser.activeSplit?.tabs, [one.id, two.id])
            let own = try open("own", in: browser)
            browser.switchSpace(to: first)
            XCTAssertEqual(browser.activeSplit?.tabs, [one.id, two.id])
            browser.switchSpace(to: second.id)
            XCTAssertEqual(browser.ownID, own.id)
            browser.select(one)
            XCTAssertEqual(browser.ownID, own.id, "The other page of the split is no other tab")
        }
    }

    func testReplacingARowsTabKeepsItInFrontAndInItsPair() {
        let (pin, loose, page) = (Tab(), Tab(), Tab())
        defer { [pin, loose, page].forEach { $0.close() } }

        var row = Parked(tabs: [pin, loose], active: pin.id, splits: [TabSplit(left: pin.id, right: loose.id)])
        row.replaceTab(at: 0, with: page)
        XCTAssertTrue(row.tabs[0] === page)
        XCTAssertTrue(row.tabs[1] === loose)
        XCTAssertEqual(row.active, page.id)
        XCTAssertEqual(row.splits.first?.tabs, [page.id, loose.id])

        var behind = Parked(tabs: [pin, loose], active: loose.id)
        behind.replaceTab(at: 0, with: page)
        XCTAssertEqual(behind.active, loose.id, "Another tab in front stays in front")
        XCTAssertTrue(behind.splits.isEmpty)
    }

    func testAPairWithThePinHoldsInEachSpace() throws {
        try withSharedPin { browser, pin in
            let first = browser.spaceID
            let second = addSpace("Second", to: browser)
            browser.newTab()
            let beside = try XCTUnwrap(browser.active)
            XCTAssertFalse(beside === pin)
            browser.showRow(browser.tabs, active: pin.id, splits: [TabSplit(left: pin.id, right: beside.id)])

            browser.switchSpace(to: second.id)
            XCTAssertTrue(browser.splits.isEmpty, "The second space has no pair of its own")
            let left = try XCTUnwrap(browser.parked[first]?.tabs.first { $0.pinID == pin.pinID })
            XCTAssertEqual(browser.parked[first]?.splits.first?.tabs, [left.id, beside.id],
                           "The first space's pair holds its own tab for the pin meanwhile")

            browser.switchSpace(to: first)
            XCTAssertEqual(browser.splits.first?.tabs, [pin.id, beside.id], "…and the page again once back")
        }
    }

    /// Keep in Every Space on a pinned split (#1687): both pins go, in their
    /// order, and the other space draws the split as it was here, sizes and
    /// all; resized there, so here. Only in This Space takes both back.
    func testAPinnedPairIsKeptInEverySpaceWhole() throws {
        try withSharedPin { browser, _ in
            let prefs = browser.prefs
            let saved = (prefs.splitView, prefs.favorites)
            defer { (prefs.splitView, prefs.favorites) = saved }
            prefs.splitView = true
            prefs.favorites = false
            let first = browser.spaceID
            let second = addSpace("Second", to: browser)
            browser.newTab()
            let one = try XCTUnwrap(browser.active)
            one.setAddressOptimistically(URL(string: "about:blank#one")!)
            browser.newTab()
            let two = try XCTUnwrap(browser.active)
            two.setAddressOptimistically(URL(string: "about:blank#two")!)
            browser.pair(two, with: one, onLeft: false)
            browser.pin(one)
            let pair = try XCTUnwrap(browser.pinnedPair(of: one))
            browser.setSplitSizes(pair.id, [0.3, 0.7])

            browser.shareEverywhere(two)
            XCTAssertTrue(one.everywhere && two.everywhere, "Both pins, from either")
            XCTAssertEqual(Array(Pins.shared(browser.profileID).suffix(2).map(\.id)), [one.pinID, two.pinID].compactMap { $0 })
            XCTAssertFalse(Pins.defs(first).contains { $0.id == one.pinID || $0.id == two.pinID })
            XCTAssertNotNil(browser.pinnedPair(of: one), "Still a pair here")

            browser.switchSpace(to: second.id)
            let there = try XCTUnwrap(browser.splits.first { pair in
                pair.tabs.compactMap { id in browser.tabs.first { $0.id == id }?.pinID } == [one.pinID, two.pinID].compactMap { $0 }
            }, "The second space has the pair, in its order")
            XCTAssertEqual(there.sizes[0], 0.3, accuracy: 0.001)
            XCTAssertEqual(there.axis, .horizontal)

            browser.setSplitSizes(there.id, [0.6, 0.4])
            browser.writeSession(now: true)
            let back = try XCTUnwrap(browser.parked[first]?.splits.first { pair in
                pair.tabs.compactMap { id in browser.parked[first]?.tabs.first { $0.id == id }?.pinID } == [one.pinID, two.pinID].compactMap { $0 }
            })
            XCTAssertEqual(back.sizes[0], 0.6, accuracy: 0.001, "Resized there, so in the first space")

            browser.switchSpace(to: first)
            let here = try XCTUnwrap(browser.tabs.first { $0.pinID == one.pinID })
            browser.keepHere(here)
            XCTAssertFalse(browser.tabs.contains { $0.pinID == one.pinID && $0.everywhere }, "Both back")
            XCTAssertFalse(browser.tabs.contains { $0.pinID == two.pinID && $0.everywhere })
            XCTAssertEqual(Array(Pins.defs(first).prefix(2).map(\.id)), [one.pinID, two.pinID].compactMap { $0 },
                           "First among this space's own, in their order")
            XCTAssertNotNil(browser.pinnedPair(of: here), "Still a pair here")
            XCTAssertFalse(browser.parked[second.id]?.tabs.contains { $0.pinID == one.pinID || $0.pinID == two.pinID } ?? false,
                           "Gone from the other space")
        }
    }

    /// Float a video when you leave its tab: the page that stays in front
    /// never leaves the screen, so nothing is asked of it; with another tab
    /// in front there, its video is asked for as before.
    func testAVideoStaysInAPageThatStaysInFront() throws {
        try withSharedPin { browser, pin in
            let second = addSpace("Second", to: browser)
            let third = addSpace("Third", to: browser)
            let floats = browser.prefs.floatsOnLeave
            defer {
                if let pending = browser.spaceFloat.pending { browser.spaceFloat.finish(pending) }
                browser.prefs.floatsOnLeave = floats
            }
            browser.prefs.floatsOnLeave = true
            _ = pin.web
            pin.playingVideo = true

            browser.switchSpace(to: second.id)
            XCTAssertTrue(browser.active === pin)
            XCTAssertNil(browser.spaceFloat.pending, "In front in both: its video isn't asked to float")

            browser.switchSpace(to: third.id, keepsPin: false)
            XCTAssertEqual(browser.active?.isBlank, true)
            XCTAssertNotNil(browser.spaceFloat.pending, "Behind another tab there: asked, as on leaving any space")
        }
    }

    // MARK: - asleep and awake

    func testAPageAsleepGoesAlongAsleep() throws {
        try withSharedPin { browser, pin in
            let second = addSpace("Second", to: browser)
            browser.newTab()
            pin.rest()
            XCTAssertNil(pin.built)

            browser.parked[second.id] = browser.loadRow(second.id)
            browser.parked[second.id]?.active = nil
            browser.switchSpace(to: second.id)
            XCTAssertTrue(try tab(for: pin, in: browser) === pin)
            XCTAssertNil(pin.built, "Nothing wakes a pin that isn't in front")
            XCTAssertTrue(pin.asleep)
        }
    }

    /// A page of the pin opened in a parked row while the space that has
    /// the pin has it asleep (an extension's tabs.update, a script) is the
    /// one kept: the page that is running isn't put down for one that isn't.
    func testAnOpenPageIsNotGivenUpForOneAsleep() throws {
        try withSharedPin { browser, pin in
            let first = browser.spaceID
            let second = addSpace("Second", to: browser)
            pin.rest()
            XCTAssertNil(pin.built)

            browser.parked[second.id] = browser.loadRow(second.id)
            let theirs = try XCTUnwrap(browser.parked[second.id]?.tabs.first { $0.pinID == pin.pinID })
            XCTAssertFalse(theirs === pin)
            theirs.wake()
            XCTAssertNotNil(theirs.built)

            browser.switchSpace(to: second.id)
            XCTAssertTrue(try tab(for: pin, in: browser) === theirs, "The second space keeps the page it has open")
            XCTAssertNotNil(theirs.built)
            XCTAssertNil(pin.built)

            // That page is the pin's from here on, and goes back with you.
            browser.switchSpace(to: first)
            XCTAssertTrue(try tab(for: pin, in: browser) === theirs)
            XCTAssertNotNil(theirs.built)
            assertOneRowEach(browser)
        }
    }

    /// Two pages open for the pin: the one that comes along is kept, and
    /// the one it replaces is put to sleep rather than left running in a
    /// row it never comes on screen from.
    func testASecondOpenPageIsPutToSleep() throws {
        try withSharedPin { browser, pin in
            let first = browser.spaceID
            let second = addSpace("Second", to: browser)
            let web = pin.web

            browser.parked[second.id] = browser.loadRow(second.id)
            let theirs = try XCTUnwrap(browser.parked[second.id]?.tabs.first { $0.pinID == pin.pinID })
            theirs.wake()
            XCTAssertNotNil(theirs.built)

            browser.switchSpace(to: second.id)
            XCTAssertTrue(try tab(for: pin, in: browser) === pin)
            XCTAssertTrue(pin.built === web)
            XCTAssertNil(theirs.built, "The other page is asleep")
            XCTAssertTrue(theirs.asleep, "…not closed: it has its address")
            XCTAssertTrue(browser.parked[first]?.tabs.contains { $0 === theirs } == true)
        }
    }

    // MARK: - a space deleted

    /// With a space of its own sign-ins on screen, the page is in the row of
    /// the last space that shared it. That row gone, the page goes to a
    /// space that stays, still open.
    func testDeletingTheSpaceThatHasThePageHandsItOn() throws {
        try withSharedPin { browser, pin in
            let first = browser.spaceID
            let second = addSpace("Second", to: browser)
            let apart = addSpace("Apart", to: browser, sharesSignIns: false)
            let web = pin.web
            browser.switchSpace(to: second.id)
            browser.switchSpace(to: apart.id)
            XCTAssertEqual(browser.sharedPinOwner, second.id)
            XCTAssertTrue(browser.parked[second.id]?.tabs.contains { $0 === pin } == true)
            let left = try XCTUnwrap(browser.parked[first]?.tabs.first { $0.pinID == pin.pinID })

            browser.forget(space: second.id)
            XCTAssertNil(browser.parked[second.id])
            XCTAssertEqual(browser.sharedPinOwner, first)
            XCTAssertTrue(browser.parked[first]?.tabs.contains { $0 === pin } == true, "The page is the first space's now")
            XCTAssertTrue(pin.built === web, "…and was never closed")
            XCTAssertFalse(browser.parkedTabs.contains { $0 === left }, "The tab it replaced went with the deleted row")
            assertOneRowEach(browser)

            browser.switchSpace(to: first)
            XCTAssertTrue(try tab(for: pin, in: browser) === pin)
            XCTAssertTrue(pin.built === web)
        }
    }

    func testDeletingTheLastSpaceThatSharedThePageLeavesNobodyHoldingIt() throws {
        try withSharedPin { browser, pin in
            let first = browser.spaceID
            let apart = addSpace("Apart", to: browser, sharesSignIns: false)
            _ = pin.web
            browser.switchSpace(to: apart.id)
            XCTAssertEqual(browser.sharedPinOwner, first)
            let theirs = try tab(for: pin, in: browser)

            browser.forget(space: first)
            XCTAssertNil(browser.sharedPinOwner)
            XCTAssertNil(browser.parked[first])
            XCTAssertTrue(try tab(for: pin, in: browser) === theirs, "The space on screen is as it was")
        }
    }

    /// Deleted in another window while this one shows it: the space is in
    /// no list by the time this window leaves it, and its page goes along
    /// all the same, by its tabs' store.
    func testAPageLeavesASpaceDeletedElsewhere() throws {
        try withSharedPin { browser, pin in
            let first = browser.spaceID
            let second = addSpace("Second", to: browser)
            let web = pin.web
            browser.switchSpace(to: second.id)
            XCTAssertTrue(try tab(for: pin, in: browser) === pin)

            Spaces.known[second.id] = nil
            browser.spaces.removeAll { $0.id == second.id }
            browser.enter(first)
            XCTAssertTrue(try tab(for: pin, in: browser) === pin)
            browser.forget(space: second.id)
            XCTAssertTrue(pin.built === web, "Its row gone, the page is still open in the first space")
            XCTAssertEqual(browser.sharedPinOwner, first)
        }
    }

    // MARK: - the pin changed

    func testOnlyInThisSpaceKeepsThePageWhereYouAre() throws {
        try withSharedPin { browser, pin in
            let first = browser.spaceID
            let second = addSpace("Second", to: browser)
            let web = pin.web
            browser.switchSpace(to: second.id)

            browser.keepHere(pin)
            XCTAssertFalse(pin.everywhere)
            XCTAssertTrue(browser.tabs.contains { $0 === pin })
            XCTAssertTrue(pin.built === web, "The page stays, this space's own pin")
            XCTAssertFalse(browser.parked[first]?.tabs.contains { $0.pinID == pin.pinID } == true,
                           "The first space let its tab for the pin go")

            browser.switchSpace(to: first)
            XCTAssertFalse(browser.tabs.contains { $0 === pin }, "A pin of one space goes nowhere")
            browser.switchSpace(to: second.id)
            XCTAssertTrue(browser.tabs.contains { $0 === pin })
            XCTAssertTrue(pin.built === web)
        }
    }

    func testASecondPinAndTheirOrderGoAlong() throws {
        try withSharedPin { browser, pin in
            let first = browser.spaceID
            let second = addSpace("Second", to: browser)
            browser.newTab()
            let other = try XCTUnwrap(browser.active)
            other.setAddressOptimistically(URL(string: "about:blank#other")!)
            browser.pin(other)
            browser.shareEverywhere(other)
            XCTAssertEqual(browser.tabs.filter(\.everywhere).map(\.id), [pin.id, other.id])

            browser.switchSpace(to: second.id)
            XCTAssertEqual(browser.tabs.filter(\.everywhere).map(\.id), [pin.id, other.id], "Both pages came, in their order")

            // Moved among the pins here: every row follows by the pin, and
            // the pages are still the ones that go back.
            browser.move(other, to: 0)
            browser.writeSession(now: true)
            XCTAssertEqual(browser.tabs.filter(\.everywhere).map(\.id), [other.id, pin.id])
            XCTAssertEqual(browser.parked[first]?.tabs.filter(\.everywhere).map(\.pinID), [other.pinID, pin.pinID])
            browser.switchSpace(to: first)
            XCTAssertEqual(browser.tabs.filter(\.everywhere).map(\.id), [other.id, pin.id])
            assertOneRowEach(browser)
        }
    }

    // MARK: - the session

    /// Nothing new is written: each space's row has one tab for the pin,
    /// as a build from before has it and expects it, and a window opened
    /// from those rows starts with the space on screen holding the page.
    func testEachRowIsWrittenWithItsOneTabForThePin() throws {
        let page = URL(string: "https://shared-pin-page.invalid/")!
        try withSharedPin(at: page) { browser, pin in
            let first = browser.spaceID
            let second = addSpace("Second", to: browser)
            browser.newTab()
            browser.parked[second.id] = browser.loadRow(second.id)
            browser.parked[second.id]?.active = nil
            browser.switchSpace(to: second.id)
            XCTAssertTrue(try tab(for: pin, in: browser) === pin)

            let rows = browser.allRows()
            for space in [first, second.id] {
                let entries = try XCTUnwrap(rows[space.uuidString]).tabs.filter { $0.pinID == pin.pinID }
                XCTAssertEqual(entries.count, 1, "One tab for the pin in each row")
                XCTAssertEqual(entries.first?.url, page.absoluteString)
            }
            let record = Browsers.record(of: browser, rows: true)
            let keys = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(record)) as? [String: Any]).keys
            XCTAssertTrue(Set(keys).isSubset(of: ["id", "space", "frame", "rows", "merge", "tucked", "folded", "sidebar"]),
                          "The window's line has nothing a build from before doesn't know: \(keys.sorted())")

            // Opened from those rows (its spaces are the file's: the first
            // alone), the space on screen is the one that has the page.
            let again = Browser(record: record)
            defer { again.closeAll() }
            XCTAssertEqual(again.spaceID, first)
            XCTAssertEqual(again.sharedPinOwner, first)
            XCTAssertEqual(again.tabs.filter { $0.pinID == pin.pinID }.count, 1)
        }
    }

    // MARK: - the scene

    /// A window with Spaces on and, in front in its first space, a pin every
    /// space shows, for `body`. Its rows are written to no file, and its pin
    /// and the spaces added to it are gone afterwards.
    private func withSharedPin(at address: URL? = nil, _ body: (Browser, Tab) throws -> Void) throws {
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.prohibited)
        let browser = Browser(record: WindowRecord())
        browser.leaveFiles()
        let prefs = browser.prefs
        let saved = prefs.usesSpaces
        prefs.usesSpaces = true
        let first = browser.spaceID
        let spaces = Set(browser.spaces.map(\.id))
        let pin = try XCTUnwrap(browser.active)
        pin.setAddressOptimistically(address ?? home)
        browser.pin(pin)
        browser.shareEverywhere(pin)
        XCTAssertTrue(pin.everywhere)
        defer {
            if browser.spaces.contains(where: { $0.id == first }) { browser.switchSpace(to: first) }
            for tab in browser.tabs where tab.pin != nil { browser.unpin(tab) }
            browser.closeAll()
            for space in browser.spaces where !spaces.contains(space.id) { Spaces.known[space.id] = nil }
            prefs.usesSpaces = saved
        }
        try body(browser, pin)
    }

    /// One more space for the window, signed in with its first unless told
    /// otherwise (withSharedPin forgets it again).
    private func addSpace(_ name: String, to browser: Browser, sharesSignIns: Bool = true) -> Space {
        let space = Space(id: UUID(), name: name, colour: 1, sharesSignIns: sharesSignIns)
        Spaces.known[space.id] = space
        browser.spaces.append(space)
        return space
    }

    /// A loose tab in the space on screen, in front.
    private func open(_ word: String, in browser: Browser, at address: URL? = nil) throws -> Tab {
        browser.newTab()
        let tab = try XCTUnwrap(browser.active)
        tab.setAddressOptimistically(address ?? URL(string: "about:blank#\(word)")!)
        return tab
    }

    /// A tab for `pin` as another row would have it, made with `configuration`.
    private func stand(in configuration: WKWebViewConfiguration, for pin: Tab, in browser: Browser) -> Tab {
        let tab = Tab(configuration: configuration)
        browser.prepare(tab)
        tab.setAddressOptimistically(home)
        tab.pin = pin.pin
        tab.pinID = pin.pinID
        tab.home = home
        tab.everywhere = true
        return tab
    }

    /// The tab the row on screen has for `pin`.
    private func tab(for pin: Tab, in browser: Browser) throws -> Tab {
        try XCTUnwrap(browser.tabs.first { $0.pinID == pin.pinID })
    }

    /// Every tab in one row only, and one tab for each shared pin in a row.
    private func assertOneRowEach(_ browser: Browser, file: StaticString = #filePath, line: UInt = #line) {
        let all = browser.tabs + browser.parkedTabs
        XCTAssertEqual(Set(all.map(ObjectIdentifier.init)).count, all.count, "A tab is in two rows", file: file, line: line)
        for row in [browser.tabs] + browser.parked.values.map(\.tabs) {
            let pins = row.filter(\.everywhere).compactMap(\.pinID)
            XCTAssertEqual(Set(pins).count, pins.count, "A row has two tabs for one pin", file: file, line: line)
        }
    }
}
