import SwiftUI
import XCTest
@testable import Search

/// Settings › Tabs › Favorites (Preferences.favorites): off until asked for,
/// kept, carried by the settings file and by iCloud, and found by the words
/// Arc's people use for it.
@MainActor
final class FavoritesSettingTests: XCTestCase {
    override class func setUp() {
        TestWorld.enter()
        super.setUp()
    }

    private func untouched(_ body: () throws -> Void) rethrows {
        let saved = Store.settings.object(forKey: "pins.favorites")
        defer { Store.settings.set(saved, forKey: "pins.favorites") }
        Store.settings.removeObject(forKey: "pins.favorites")
        try body()
    }

    func testOffUntilAskedForAndKeptOnceTurnedOn() {
        untouched {
            let prefs = Preferences()
            XCTAssertFalse(prefs.favorites, "nobody's column changes under them")
            XCTAssertNil(Store.settings.object(forKey: "pins.favorites"), "nothing written just for reading it")
            prefs.favorites = true
            XCTAssertEqual(Store.settings.object(forKey: "pins.favorites") as? Bool, true)
            XCTAssertTrue(Preferences().favorites)
            prefs.favorites = false
            XCTAssertFalse(Preferences().favorites)
        }
    }

    func testTheTilesAndTheSharingEachTakeWhatTheyNeed() {
        let prefs = Preferences()
        let was = (prefs.favorites, prefs.defaultSidebar, prefs.sideIcons, prefs.usesSpaces, prefs.sharesPins)
        defer { (prefs.favorites, prefs.defaultSidebar, prefs.sideIcons, prefs.usesSpaces, prefs.sharesPins) = was }
        prefs.favorites = true
        prefs.defaultSidebar = true
        prefs.sideIcons = false
        prefs.usesSpaces = true
        prefs.sharesPins = true
        XCTAssertTrue(prefs.defaultLayout.showsFavoriteTiles)
        XCTAssertTrue(prefs.sharesSquares)
        prefs.sideIcons = true
        XCTAssertFalse(prefs.defaultLayout.showsFavoriteTiles, "the column of icons keeps its one width of tile")
        XCTAssertTrue(prefs.sharesSquares, "…and its squares are still the favourites")
        prefs.sideIcons = false
        prefs.defaultSidebar = false
        XCTAssertFalse(prefs.defaultLayout.showsFavoriteTiles, "across the top a pin is a tab of the strip")
        XCTAssertTrue(prefs.sharesSquares)
        prefs.defaultSidebar = true
        prefs.usesSpaces = false
        XCTAssertTrue(prefs.defaultLayout.showsFavoriteTiles)
        XCTAssertFalse(prefs.sharesSquares, "one space: its squares are its own")
        prefs.usesSpaces = true
        prefs.favorites = false
        XCTAssertFalse(prefs.defaultLayout.showsFavoriteTiles || prefs.sharesSquares)
    }

    func testTheSettingsFileCarriesIt() throws {
        let prefs = Preferences()
        let shortcuts = ShortcutStore()
        let was = prefs.favorites
        defer { prefs.favorites = was }
        prefs.favorites = true
        let data = try SettingsFile.data(prefs, shortcuts: shortcuts)
        prefs.favorites = false
        let reading = try XCTUnwrap(SettingsFile.read(data, against: prefs, shortcuts: shortcuts))
        XCTAssertEqual(reading.changes.map(\.key), ["pins.favorites"])
        reading.apply()
        XCTAssertTrue(prefs.favorites)
    }

    func testICloudCarriesIt() {
        let prefs = Preferences()
        let was = prefs.favorites
        defer { prefs.favorites = was }
        prefs.favorites = true
        let items = SyncSettings.items(prefs)
        XCTAssertEqual(items["set:pins.favorites"], "true")
        prefs.favorites = false
        SyncSettings.apply(items, to: prefs)
        XCTAssertTrue(prefs.favorites)
    }

    func testFindASettingFindsIt() {
        for words in ["favorites", "favourites", "favorite", "large icons", "every space"] {
            XCTAssertTrue(SettingsIndex.find(words).contains { $0.id == "pins.favorites" }, words)
        }
        let row = SettingsIndex.item("pins.favorites")
        XCTAssertEqual(row?.page, .tabs, "beside the pins' other settings")
        XCTAssertEqual(row?.findOnly, false)
    }
}

/// Favorites turned on gathers the squares every space has (Pins.gather):
/// only those, once each, rows and pairs left alone. In memory only.
@MainActor
final class FavoritesGatherTests: XCTestCase {
    override class func setUp() {
        TestWorld.enter()
        super.setUp()
    }

    private func def(_ site: String, listed: Bool? = nil, pair: UUID? = nil, folder: UUID? = nil) -> PinDef {
        PinDef(id: UUID(), letter: String(site.prefix(1)).uppercased(), home: "https://\(site).example/",
               title: site, name: nil, listed: listed, folder: folder, pair: pair)
    }

    func testASquareEverySpaceHasIsOneFavouriteAsTheFirstSpaceHasIt() {
        let (one, two, three) = (UUID(), UUID(), UUID())
        let mail = def("mail"), mail2 = def("mail"), mail3 = def("mail")
        let news = def("news"), news2 = def("news")
        let only = def("only")
        let gathered = Pins.gather([one: [mail, news, only], two: [news2, mail2], three: [mail3]],
                                   spaces: [one, two, three], shared: [])
        XCTAssertEqual(gathered.shared, [mail], "in every space: one favourite, the first space's")
        XCTAssertEqual(gathered.bySpace[one], [news, only], "news is not in the third space: it stays")
        XCTAssertEqual(gathered.bySpace[two], [news2])
        XCTAssertEqual(gathered.bySpace[three], [])
    }

    func testTheSameSiteFarFromItsAddressIsTheSameSquare() {
        let (one, two) = (UUID(), UUID())
        let mail = PinDef(id: UUID(), letter: "M", home: "https://mail.google.com/", title: "Mail", name: nil)
        let wandered = PinDef(id: UUID(), letter: "G", home: "https://mail.google.com/mail/u/0/", title: "Gmail", name: nil)
        let gathered = Pins.gather([one: [mail], two: [wandered]], spaces: [one, two], shared: [])
        XCTAssertEqual(gathered.shared, [mail])
        XCTAssertEqual(gathered.bySpace[two], [])
    }

    func testRowsPairsAndWhatIsAlreadyAFavouriteAreLeftAlone() {
        let (one, two) = (UUID(), UUID())
        let pair = UUID()
        let row = def("docs", listed: true), row2 = def("docs", listed: true)
        let paired = def("chat", pair: pair), paired2 = def("chat", pair: pair)
        let kept = def("mail"), copy = def("mail"), copy2 = def("mail")
        let gathered = Pins.gather([one: [copy, row, paired], two: [row2, paired2, copy2]],
                                   spaces: [one, two], shared: [kept])
        XCTAssertEqual(gathered.shared, [kept], "the favourite there was stands for its site")
        XCTAssertEqual(gathered.bySpace[one], [row, paired])
        XCTAssertEqual(gathered.bySpace[two], [row2, paired2])
    }

    func testOneSpaceGathersEverySquareAndASecondGatheringFindsNothing() {
        let one = UUID()
        let a = def("a"), b = def("b", folder: UUID()), row = def("c", listed: true)
        let gathered = Pins.gather([one: [a, b, row]], spaces: [one], shared: [])
        XCTAssertEqual(gathered.shared.map(\.id), [a.id, b.id])
        XCTAssertNil(gathered.shared[1].folder, "a favourite is in no folder")
        XCTAssertEqual(gathered.bySpace[one], [row])
        let again = Pins.gather(gathered.bySpace, spaces: [one], shared: gathered.shared)
        XCTAssertEqual(again.shared, gathered.shared)
        XCTAssertEqual(again.bySpace[one], [row])
    }

    func testNoSpacesNothingMoves() {
        let one = UUID(), a = def("a")
        let gathered = Pins.gather([one: [a]], spaces: [], shared: [])
        XCTAssertEqual(gathered.bySpace[one], [a])
        XCTAssertEqual(gathered.shared, [])
    }
}

/// A window with Spaces on: with Favorites on, a pin is its space's own
/// until Add to Favorites puts it in every space, as in Arc, and switched
/// on, the squares every space has come together; with it off, a square is
/// its space's own, as before. Without a window on screen, its rows written
/// to no file.
@MainActor
final class FavoritesSharingTests: XCTestCase {
    override class func setUp() {
        TestWorld.enter()
        super.setUp()
    }

    private func page(_ word: String) -> URL { URL(string: "about:blank#favourite-\(word)")! }

    private func withSpaces(favorites: Bool, _ body: (Browser, Space) throws -> Void) throws {
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.prohibited)
        let browser = Browser(record: WindowRecord())
        browser.leaveFiles()
        let prefs = browser.prefs
        let saved = (prefs.usesSpaces, prefs.sharesPins, prefs.favorites, prefs.listsPins)
        prefs.usesSpaces = true
        prefs.sharesPins = true
        prefs.listsPins = false
        prefs.favorites = favorites
        let first = browser.spaceID
        let spaces = Set(browser.spaces.map(\.id))
        let second = Space(id: UUID(), name: "Second", colour: 1, sharesSignIns: true)
        Spaces.known[second.id] = second
        browser.spaces.append(second)
        defer {
            if browser.spaces.contains(where: { $0.id == first }) { browser.switchSpace(to: first) }
            for tab in browser.tabs where tab.pin != nil { browser.unpin(tab) }
            browser.closeAll()
            for space in [first, second.id] { Pins.set(space, [], from: browser) }
            Pins.setShared([], from: browser)
            for space in browser.spaces where !spaces.contains(space.id) { Spaces.known[space.id] = nil }
            (prefs.usesSpaces, prefs.sharesPins, prefs.favorites, prefs.listsPins) = saved
            settle()
        }
        try body(browser, second)
    }

    /// The switches' own observers run on the next turn of the run loop.
    private func settle() { RunLoop.main.run(until: Date().addingTimeInterval(0.05)) }

    private func open(_ word: String, in browser: Browser) throws -> Search.Tab {
        if browser.active?.isBlank != true { browser.newTab() }
        let tab = try XCTUnwrap(browser.active)
        tab.setAddressOptimistically(page(word))
        return tab
    }

    func testWithFavoritesOnASquarePinnedInOneSpaceStaysThere() throws {
        try withSpaces(favorites: true) { browser, second in
            let first = browser.spaceID
            let mail = try open("mail", in: browser)
            browser.pin(mail)
            XCTAssertFalse(mail.everywhere, "Pin keeps it in its space, as Arc's Pin Tab")
            XCTAssertEqual(Pins.shared(browser.profileID), [])
            XCTAssertEqual(Pins.defs(first).map(\.id), [mail.pinID].compactMap { $0 })
            browser.switchSpace(to: second.id)
            XCTAssertTrue(browser.squarePins.isEmpty, "the second space doesn't have it")
        }
    }

    func testAddToFavoritesPutsItInEverySpace() throws {
        try withSpaces(favorites: true) { browser, second in
            let first = browser.spaceID
            let mail = try open("mail", in: browser)
            browser.addToFavorites(mail)
            XCTAssertTrue(mail.everywhere, "a favourite")
            XCTAssertEqual(Pins.shared(browser.profileID).map(\.id), [mail.pinID].compactMap { $0 })
            XCTAssertEqual(Pins.defs(first), [], "…and none of the space's own")

            browser.switchSpace(to: second.id)
            XCTAssertEqual(browser.squarePins.map(\.pinID), [mail.pinID], "the second space has it too")

            // One added from there joins them, after the first.
            let news = try open("news", in: browser)
            browser.addToFavorites(news)
            XCTAssertTrue(news.everywhere)
            XCTAssertEqual(browser.squarePins.map(\.pinID), [mail.pinID, news.pinID])
            browser.switchSpace(to: first)
            XCTAssertEqual(browser.squarePins.map(\.pinID), [mail.pinID, news.pinID], "…in both")
        }
    }

    func testWithFavoritesOnARowStaysTheSpacesOwnUntilAddedToFavorites() throws {
        try withSpaces(favorites: true) { browser, second in
            browser.prefs.listsPins = true
            let docs = try open("docs", in: browser)
            browser.pin(docs, listed: true)
            XCTAssertFalse(docs.everywhere, "a row is the space's own, as Arc's pinned tabs are")
            browser.setListed(docs, false)
            XCTAssertFalse(docs.everywhere, "shown as a square, still the space's own")
            browser.setListed(docs, true)
            browser.addToFavorites(docs)
            XCTAssertTrue(docs.everywhere, "added, it is a favourite")
            XCTAssertFalse(docs.listed, "…a square")
            browser.switchSpace(to: second.id)
            XCTAssertEqual(browser.squarePins.map(\.pinID), [docs.pinID])
        }
    }

    func testWithFavoritesOffASquareIsTheSpacesOwn() throws {
        try withSpaces(favorites: false) { browser, second in
            let first = browser.spaceID
            let mail = try open("mail", in: browser)
            browser.pin(mail)
            XCTAssertFalse(mail.everywhere)
            XCTAssertEqual(Pins.shared(browser.profileID), [])
            XCTAssertEqual(Pins.defs(first).map(\.id), [mail.pinID].compactMap { $0 })
            browser.switchSpace(to: second.id)
            XCTAssertTrue(browser.squarePins.isEmpty, "the second space doesn't have it")
        }
    }

    func testTurnedOnTheSquaresEverySpaceHasComeTogether() throws {
        try withSpaces(favorites: false) { browser, second in
            let first = browser.spaceID
            let mail = try open("mail", in: browser)
            browser.pin(mail)
            let only = try open("only", in: browser)
            browser.pin(only)
            browser.switchSpace(to: second.id)
            let copy = try open("mail", in: browser)
            browser.pin(copy)
            XCTAssertEqual(browser.squarePins.count, 1)

            browser.prefs.favorites = true
            settle()
            XCTAssertEqual(Pins.shared(browser.profileID).map(\.id), [mail.pinID].compactMap { $0 },
                           "the site in both spaces is one favourite, as the first space had it")
            XCTAssertEqual(browser.squarePins.map(\.pinID), [mail.pinID], "the second space shows the favourite")
            XCTAssertFalse(browser.tabs.contains { $0 === copy }, "…in place of its own copy")
            browser.switchSpace(to: first)
            XCTAssertEqual(browser.squarePins.map(\.pinID), [mail.pinID, only.pinID])
            XCTAssertTrue(mail.everywhere)
            XCTAssertFalse(only.everywhere, "a square of one space stays its own")

            // Off again, nothing moves: the favourite is a pin every space
            // shows, as Keep in Every Space leaves one.
            browser.prefs.favorites = false
            settle()
            XCTAssertEqual(browser.squarePins.map(\.pinID), [mail.pinID, only.pinID])
            XCTAssertTrue(mail.everywhere)
        }
    }

    func testTheSharedListGoesThroughICloudAndBack() throws {
        try withSpaces(favorites: true) { browser, second in
            let first = browser.spaceID
            let mail = try open("mail", in: browser)
            browser.addToFavorites(mail)
            let shared = Pins.shared(browser.profileID)
            let own = [first: Pins.defs(first), second.id: Pins.defs(second.id)]
            let items = SyncItems.pins(bySpace: own, shared: shared, base: [:])
            let back = SyncItems.applyPins(items, spaces: [first, second.id], local: [:], localShared: [])
            XCTAssertEqual(back.shared.map(\.id), shared.map(\.id))
            XCTAssertEqual(back.shared.first?.home, page("mail").absoluteString)
            XCTAssertEqual(back.bySpace[first] ?? [], [])
            XCTAssertEqual(back.bySpace[second.id] ?? [], [])
        }
    }
}

/// Favorites' tiles in the column (SideBar.pinCells): about half as tall
/// again as a square, three to a row at the column's narrowest and four
/// from its usual width on, wider rather than taller past that; the squares
/// as they always were with it off.
@MainActor
final class FavoritesTileTests: XCTestCase {
    private func room(_ column: CGFloat) -> CGFloat { column - 2 * Metrics.sideInset }
    private func perRow(_ cells: [CGRect]) -> [Int] {
        Dictionary(grouping: cells, by: \.minY).sorted { $0.key < $1.key }.map(\.value.count)
    }

    func testTheUsualColumnTakesFourTilesToARow() {
        let cells = SideBar.pinCells(8, room: room(Metrics.side), tiles: true)
        XCTAssertEqual(perRow(cells), [4, 4])
        for cell in cells {
            XCTAssertEqual(cell.height, Metrics.favoriteTile)
            XCTAssertGreaterThanOrEqual(cell.width, Metrics.favoriteLeast)
        }
        XCTAssertGreaterThanOrEqual(Metrics.favoriteTile, 48)
        XCTAssertLessThanOrEqual(Metrics.favoriteTile, 56)
    }

    /// 176, the column's least before it went down to Metrics.sideMin
    /// (#767), takes three; the narrowest two, still tiles.
    func testANarrowColumnTakesThreeAndTheNarrowestTwo() {
        let cells = SideBar.pinCells(7, room: room(176), tiles: true)
        XCTAssertEqual(perRow(cells), [3, 2, 2])
        let width = cells[0].width
        XCTAssertGreaterThanOrEqual(width, Metrics.favoriteLeast)
        XCTAssertEqual(cells[0].height, min(Metrics.favoriteTile, width), "never taller than wide")
        XCTAssertGreaterThan(cells[0].height, 44, "…and still a tile, not a square")
        let least = SideBar.pinCells(7, room: room(Metrics.sideMin), tiles: true)
        XCTAssertEqual(perRow(least), [2, 2, 2, 1])
        XCTAssertGreaterThanOrEqual(least[0].width, Metrics.favoriteLeast)
        XCTAssertGreaterThan(least[0].height, 44, "still a tile at the least width")
    }

    func testTheWidestColumnHasWiderTilesNotMore() {
        let cells = SideBar.pinCells(8, room: room(Metrics.sideMax), tiles: true)
        XCTAssertEqual(perRow(cells), [4, 4])
        XCTAssertEqual(cells[0].height, Metrics.favoriteTile)
        XCTAssertGreaterThan(cells[0].width, 1.5 * Metrics.favoriteTile)
    }

    func testAFewTilesKeepThreePlacesAndEveryRowFillsTheColumn() {
        let room = room(Metrics.side)
        let two = SideBar.pinCells(2, room: room, tiles: true)
        XCTAssertEqual(two.count, 2)
        XCTAssertEqual(two[0].width * 3 + 6 * 2, room, accuracy: 0.5, "a lone row keeps three places")
        for n in 1...12 {
            let cells = SideBar.pinCells(n, room: room, tiles: true)
            XCTAssertEqual(cells.count, n)
            // Up to three are the one row of three places.
            for row in Dictionary(grouping: cells, by: \.minY).values where n > 3 {
                XCTAssertEqual(row.map(\.maxX).max() ?? 0, room, accuracy: 0.5, "\(n): a row runs edge to edge")
            }
        }
    }

    func testWithItOffTheSquaresAreAsTheyWere() {
        let cells = SideBar.pinCells(8, room: room(Metrics.side), tiles: false)
        XCTAssertEqual(perRow(cells), [4, 4])
        XCTAssertTrue(cells.allSatisfy { $0.height == 32 }, "the classic square")
        let tiles = SideBar.pinCells(8, room: room(Metrics.side), tiles: true)
        XCTAssertGreaterThan(tiles[0].height, cells[0].height * 1.5)
    }

    func testTheColumnOfIconsKeepsItsOneWidthOfTile() {
        let cells = SideBar.pinCells(3, room: Metrics.iconTile, tiles: false)
        XCTAssertEqual(perRow(cells), [1, 1, 1])
        XCTAssertTrue(cells.allSatisfy { $0.width == Metrics.iconTile && $0.height == Metrics.iconTile })
    }
}

/// A favourite's tile shows no title: its name is said where you point at
/// it, by the glance's card or the tooltip, and at the head of its menu.
@MainActor
final class FavoritesNameTests: XCTestCase {
    override class func setUp() {
        TestWorld.enter()
        super.setUp()
    }

    func testTheNameGivenIsSaidOverThePagesTitle() {
        let tab = Search.Tab()
        defer { tab.close() }
        tab.restore(url: URL(string: "about:blank#favourite-name")!, title: "Inbox (3) - Mail", name: nil)
        XCTAssertEqual(PinPreviewCard.heading(tab), "Inbox (3) - Mail", "no name: the page's title")
        tab.name = "Work mail"
        XCTAssertEqual(PinPreviewCard.heading(tab), "Work mail")
        XCTAssertEqual(tab.label, "Work mail", "the tooltip, with the glance off")
        tab.name = "  "
        XCTAssertEqual(PinPreviewCard.heading(tab), "Inbox (3) - Mail", "a blank name is none")
    }
}

/// The top of the column drawn with Favorites off and on, in a borderless
/// window far off every screen: the tiles stand taller than the squares,
/// in light and in dark. LUN_PICTURES keeps the pictures.
@MainActor
final class FavoritesDrawnTests: XCTestCase {
    private var browsers: [Browser] = []
    private var windows: [NSWindow] = []
    private var restore: (() -> Void)?

    override class func setUp() {
        TestWorld.enter()
        super.setUp()
    }

    override func tearDown() async throws {
        for window in windows { window.contentView = nil; window.close() }
        for browser in browsers {
            for tab in browser.tabs where tab.pin != nil { browser.unpin(tab) }
            browser.closeAll()
        }
        restore?()
        windows.removeAll()
        browsers.removeAll()
        try await Task.sleep(for: .milliseconds(200))
        try await super.tearDown()
    }

    /// A site's icon as a favicon would be: a symbol on a colour.
    private func icon(_ symbol: String, _ hue: CGFloat) -> NSImage {
        NSImage(size: NSSize(width: 32, height: 32), flipped: false) { rect in
            NSColor(hue: hue, saturation: 0.62, brightness: 0.86, alpha: 1).setFill()
            NSBezierPath(roundedRect: rect, xRadius: 7, yRadius: 7).fill()
            let mark = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)?
                .withSymbolConfiguration(.init(pointSize: 17, weight: .semibold))
            if let mark {
                let tinted = NSImage(size: mark.size, flipped: false) { inner in
                    mark.draw(in: inner)
                    NSColor.white.set()
                    inner.fill(using: .sourceAtop)
                    return true
                }
                tinted.draw(in: NSRect(x: (32 - mark.size.width) / 2, y: (32 - mark.size.height) / 2,
                                       width: mark.size.width, height: mark.size.height))
            }
            return true
        }
    }

    private func picture(_ host: NSView, name: String) async throws -> NSBitmapImageRep {
        try await Task.sleep(for: .milliseconds(600))
        host.layoutSubtreeIfNeeded()
        let rep = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
        host.cacheDisplay(in: host.bounds, to: rep)
        if let folder = ProcessInfo.processInfo.environment["LUN_PICTURES"],
           let png = rep.representation(using: .png, properties: [:]) {
            try png.write(to: URL(fileURLWithPath: folder).appendingPathComponent("\(name).png"))
        }
        return rep
    }

    /// How far down the column something other than its ground is drawn,
    /// in points from the top, scanning the left half.
    private func inkedRows(_ rep: NSBitmapImageRep) -> Set<Int> {
        let scale = CGFloat(rep.pixelsWide) / rep.size.width
        guard let ground = rep.colorAt(x: 2, y: rep.pixelsHigh - 2)?.usingColorSpace(.deviceRGB) else { return [] }
        var rows = Set<Int>()
        for y in 0..<rep.pixelsHigh {
            for x in stride(from: 0, to: rep.pixelsWide / 2, by: 2) {
                guard let p = rep.colorAt(x: x, y: y)?.usingColorSpace(.deviceRGB) else { continue }
                if abs(p.redComponent - ground.redComponent) + abs(p.blueComponent - ground.blueComponent) > 0.02 {
                    rows.insert(Int(CGFloat(y) / scale)); break
                }
            }
        }
        return rows
    }

    func testTheTilesStandTallerThanTheSquares() async throws {
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.prohibited)
        let prefs = Shared.prefs
        let was = (prefs.defaultSidebar, prefs.sideIcons, prefs.favorites, prefs.listsPins, prefs.usesSpaces,
                   prefs.usesTabGroups, prefs.pinPreviews, prefs.sideWidth)
        restore = {
            (prefs.defaultSidebar, prefs.sideIcons, prefs.favorites, prefs.listsPins, prefs.usesSpaces,
             prefs.usesTabGroups, prefs.pinPreviews, prefs.sideWidth) = was
        }
        prefs.defaultSidebar = true
        prefs.sideIcons = false
        prefs.listsPins = true
        prefs.usesSpaces = false
        prefs.usesTabGroups = false
        prefs.favorites = false
        prefs.sideWidth = Metrics.side
        let browser = Browser(record: WindowRecord())
        browser.leaveFiles()
        browsers.append(browser)

        let sites: [(String, String, CGFloat)] = [
            ("mail", "envelope.fill", 0.58), ("calendar", "calendar", 0.0), ("music", "music.note", 0.93),
            ("maps", "map.fill", 0.36), ("chat", "bubble.left.fill", 0.75), ("notes", "note.text", 0.12),
            ("photos", "photo.fill", 0.48),
        ]
        func open(_ word: String, title: String) -> Search.Tab {
            if browser.tabs.last?.isBlank == false { browser.newTab() }
            let tab = browser.tabs.last!
            tab.restore(url: URL(string: "https://\(word).example/")!, title: title)
            return tab
        }
        for (word, symbol, hue) in sites {
            let tab = open(word, title: word.capitalized)
            tab.icon = icon(symbol, hue)
            browser.pin(tab)
        }
        for (word, title, symbol, hue) in [("docs", "Project plan", "doc.text.fill", 0.6), ("tasks", "This week", "checklist", 0.08)] {
            let tab = open(word, title: title)
            tab.icon = icon(symbol, hue)
            browser.pin(tab, listed: true)
        }
        for (word, title, symbol, hue) in [("news", "Morning briefing", "newspaper.fill", 0.02),
                                           ("recipes", "Fish soup, the west coast way", "fork.knife", 0.3)] {
            open(word, title: title).icon = icon(symbol, hue)
        }
        if let first = browser.squarePins.first { browser.select(first) }

        var heights: [Bool: Int] = [:]
        for dark in [false, true] {
            for on in [false, true] {
                prefs.favorites = on
                let host = NSHostingView(rootView: SideBar(browser: browser, prefs: prefs)
                    .frame(width: Metrics.side, height: 460))
                let window = NSWindow(contentRect: NSRect(x: -20_000, y: -20_000, width: Metrics.side, height: 460),
                                      styleMask: .borderless, backing: .buffered, defer: false)
                window.isReleasedWhenClosed = false
                window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
                window.contentView = host
                window.orderFrontRegardless()
                XCTAssertFalse(NSScreen.screens.contains { $0.frame.intersects(window.frame) }, "never on a screen")
                windows.append(window)
                let rep = try await picture(host, name: "favorites-\(on ? "on" : "off")-\(dark ? "dark" : "light")")
                heights[on] = inkedRows(rep).count
            }
        }
        // Seven squares are two rows either way; as tiles each row is 52
        // points rather than 32, so the column's top is inked 40 more.
        let off = try XCTUnwrap(heights[false]), on = try XCTUnwrap(heights[true])
        XCTAssertGreaterThan(on - off, 30, "off \(off), on \(on)")
    }
}
