import AppKit
import WebKit
import XCTest
@testable import Search

/// An icon a page changes to after loading is its account's: Gmail draws
/// its unread count into its icon, at the same address in every profile,
/// and the count went to every tab and pin that had none of its own (#1395).
@MainActor
final class LiveIconTests: XCTestCase {
    private let icons = Favicons.shared
    private var home = WKWebsiteDataStore.default(), work = WKWebsiteDataStore.default()
    private var tabs: [Tab] = []
    private var site = ""

    override class func setUp() {
        TestWorld.enter()
        super.setUp()
    }

    override func setUp() async throws {
        _ = NSApplication.shared
        icons.forgetAll()
        home = WKWebsiteDataStore(forIdentifier: UUID())
        work = WKWebsiteDataStore(forIdentifier: UUID())
        site = "\(UUID().uuidString.lowercased()).example"
    }

    override func tearDown() async throws {
        tabs.forEach { $0.close() }
        tabs = []
        icons.forgetAll()
    }

    func testACountStaysWithItsAccountAndAPinAsleepElsewhereWearsTheSitesIcon() async throws {
        let mine = tab(in: home), mineAsleep = tab(in: home), theirs = tab(in: work)
        try await load(mine)
        for tab in tabs { tab.adoptIcon() }
        XCTAssertEqual(tabs.map(ink), [.green, .green, .green], "the site's own goes to every tab at once")

        try await draw(.red, in: mine)
        for tab in tabs { tab.adoptIcon() }
        XCTAssertEqual(ink(mine), .red)
        XCTAssertEqual(ink(mineAsleep), .red, "the same account's other tab has its count, as before")
        XCTAssertEqual(ink(theirs), .green, "another account's doesn't")

        try await load(theirs)
        try await draw(.blue, in: theirs)
        for tab in tabs { tab.adoptIcon() }
        XCTAssertEqual(tabs.map(ink), [.red, .red, .blue])

        // Read: the page shows the site's again.
        try await load(mine)
        for tab in tabs { tab.adoptIcon() }
        XCTAssertEqual(tabs.map(ink), [.green, .green, .blue])
    }

    func testTwoAccountsOfOneProfileAreTwoPages() async throws {
        let first = tab(in: home)
        try await load(first)
        try await draw(.red, in: first)
        XCTAssertEqual(ink(tab(in: home, at: "/mail/u/1/")), .green, "/u/1 starts with the site's icon, not /u/0's count")
    }

    func testEachAccountsIconIsThereAfterARelaunch() async throws {
        let mine = tab(in: home), theirs = tab(in: work)
        for (tab, ink) in [(mine, Ink.red), (theirs, .blue)] {
            try await load(tab)
            try await draw(ink, in: tab)
        }
        icons.flush()
        let again = Favicons(), url = mine.address
        XCTAssertEqual(ink(again.worn(for: url, account: mine.account)), .red)
        XCTAssertEqual(ink(again.worn(for: url, account: theirs.account)), .blue)
        XCTAssertEqual(ink(again.worn(for: url, account: "new")), .green)
        XCTAssertEqual(ink(again.cached(for: url)), .green, "a list names no account")
        XCTAssertEqual(ink(again.cached(site)), .green)

        // The space deleted, and its store with it.
        again.forget(store: try XCTUnwrap(work.identifier))
        XCTAssertEqual(ink(again.worn(for: url, account: theirs.account)), .green)
        XCTAssertEqual(ink(again.cached(for: url)), .red, "one account left: lists show what its page last wore, as before")
    }

    /// A page that drew its icon before it was first asked.
    func testTheSitesIconIsFetchedWhenThePageDrewItsOwnFirst() async throws {
        let mine = tab(in: home), theirs = tab(in: work)
        try await draw(.red, in: mine)
        theirs.adoptIcon()
        XCTAssertEqual(ink(mine), .red)
        XCTAssertEqual(ink(theirs), .green)
    }

    /// A server that sends each account its own icon from the start.
    func testAnIconDeclaredDifferentlyToEachAccountStaysWithEach() async throws {
        let mine = tab(in: home), theirs = tab(in: work)
        for (tab, ink) in [(mine, Ink.red), (theirs, .blue)] {
            let icon = try picture(ink)
            await icons.download([icon], site: site, page: "/mail/u/0/", dark: Favicons.dark, shy: false, for: tab, declared: [icon])
        }
        XCTAssertEqual(ink(tab(in: home)), .red)
        XCTAssertEqual(ink(tab(in: work)), .blue)
    }

    /// The index 0.4.6 left: the last count any account's page drew, as the
    /// page's icon.
    func testACountKeptForEveryAccountBeforeGoesOnceThePageIsSeen() async throws {
        let mine = tab(in: home), theirs = tab(in: work)
        try await load(mine)
        try await draw(.red, in: mine)
        icons.flush()
        let index = Store.folder.appendingPathComponent("icons/pages.json")
        var kept = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: index)) as? [String: [String: [String: Any]]])
        var page = try XCTUnwrap(kept[site]?["/mail/u/0/"])
        let own = try XCTUnwrap((page["own"] as? [String: [String: String]])?[try XCTUnwrap(mine.account)])
        let count = try XCTUnwrap(own["light"] ?? own["dark"])
        page["own"] = nil
        page["light"] = count
        page["dark"] = count
        kept[site]?["/mail/u/0/"] = page
        try JSONSerialization.data(withJSONObject: kept).write(to: index)

        let again = Favicons(), logo = try picture(.green)
        XCTAssertEqual(ink(again.worn(for: mine.address, account: mine.account)), .red, "until then, as it was")
        await again.download([logo], site: site, page: "/mail/u/0/", dark: Favicons.dark, shy: false, for: mine, declared: [logo])
        XCTAssertEqual(ink(again.worn(for: mine.address, account: theirs.account)), .green)
        XCTAssertFalse(try String(contentsOf: flushed(again, index), encoding: .utf8).contains(count))
    }

    private func flushed(_ icons: Favicons, _ index: URL) -> URL {
        icons.flush()
        return index
    }

    func testAPrivateTabsIconIsItsOwn() async throws {
        let lone = Tab(shy: true), other = Tab(shy: true), plain = tab(in: home)
        tabs += [lone, other]
        for tab in [lone, other] { tab.restore(url: try XCTUnwrap(plain.address), title: "Inbox") }
        try await load(lone)
        try await draw(.red, in: lone)
        for tab in tabs { tab.adoptIcon() }
        XCTAssertEqual(ink(lone), .red)
        XCTAssertEqual(ink(other), .green)
        XCTAssertNil(plain.icon)
    }

    /// An answer that comes after a later change of the page's icon.
    func testALateAnswerDoesNotReplaceANewerIcon() async throws {
        let mine = tab(in: home), logo = try picture(.green)
        mine.iconAsks = 2
        let red = try picture(.red)
        await icons.download([red], site: site, page: "/mail/u/0/", dark: Favicons.dark, shy: false, for: mine, declared: [logo], ask: 2)
        await icons.download([logo], site: site, page: "/mail/u/0/", dark: Favicons.dark, shy: false, for: mine, declared: [logo], ask: 1)
        mine.adoptIcon()
        XCTAssertEqual(ink(mine), .red)
    }

    // MARK: -

    private enum Ink: Equatable { case red, green, blue }

    private func tab(in store: WKWebsiteDataStore, at path: String = "/mail/u/0/") -> Tab {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = store
        let tab = Tab(configuration: configuration)
        tab.restore(url: URL(string: "https://\(site)\(path)")!, title: "Inbox")
        tabs.append(tab)
        return tab
    }

    /// The page as it loads, with the site's green icon.
    private func load(_ tab: Tab) async throws {
        let logo = try picture(.green)
        await icons.download([logo], site: site, page: "/mail/u/0/", dark: Favicons.dark, shy: tab.shy, for: tab, declared: [logo])
    }

    /// The page's script puts its own in.
    private func draw(_ ink: Ink, in tab: Tab) async throws {
        await icons.download([try picture(ink)], site: site, page: "/mail/u/0/", dark: Favicons.dark, shy: tab.shy, for: tab,
                             declared: [try picture(.green)])
    }

    private func picture(_ ink: Ink) throws -> URL {
        let rep = try XCTUnwrap(NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 32, pixelsHigh: 32,
                                                 bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true,
                                                 isPlanar: false, colorSpaceName: .deviceRGB,
                                                 bytesPerRow: 0, bitsPerPixel: 0))
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        (ink == .red ? NSColor.systemRed : ink == .green ? .systemGreen : .systemBlue).setFill()
        NSRect(x: 0, y: 0, width: 32, height: 32).fill()
        NSGraphicsContext.restoreGraphicsState()
        let png = try XCTUnwrap(rep.representation(using: .png, properties: [:]))
        return try XCTUnwrap(URL(string: "data:image/png;base64," + png.base64EncodedString()))
    }

    private func ink(_ tab: Tab) -> Ink? { ink(tab.icon) }

    private func ink(_ image: NSImage?) -> Ink? {
        guard let tiff = image?.tiffRepresentation, let rep = NSBitmapImageRep(data: tiff),
              let c = rep.colorAt(x: rep.pixelsWide / 2, y: rep.pixelsHigh / 2)?.usingColorSpace(.deviceRGB)
        else { return nil }
        let most = max(c.redComponent, c.greenComponent, c.blueComponent)
        return most == c.redComponent ? .red : most == c.greenComponent ? .green : .blue
    }
}
