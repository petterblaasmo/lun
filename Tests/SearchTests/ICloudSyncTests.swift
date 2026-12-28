import Foundation
import XCTest
import AppKit
import CloudKit
@testable import Search

/// Sync with iCloud (ICloudSync.swift), against SYNC.md: the
/// JSON both apps read, latest wins, joining merges, no echo, what never
/// goes up. CloudKit itself never runs here: the engine is a stand-in that
/// keeps what would be sent and hands over what iCloud "has", and this Mac
/// is a stand-in too.
@MainActor
final class ICloudSyncTests: XCTestCase {
    override class func setUp() {
        TestWorld.enter()
        super.setUp()
    }

    // MARK: - stand-ins

    /// Set while a CKSyncEngine delegate callback runs, the way CloudKit
    /// marks one: a task-local, which a Task started inside inherits and a
    /// detached one doesn't.
    enum Callback {
        @TaskLocal static var inside = false
    }

    /// iCloud, as far as one device can tell.
    final class FakeEngine: ICloudEngine {
        weak var sync: ICloudSync?
        /// What iCloud has, handed over on the next fetch.
        var cloud: [(key: String, data: Data, at: Date)] = []
        /// Records another device deleted, told on the next fetch.
        var gone: [String] = []
        var saved: [String] = []
        var deleted: [String] = []
        var fetches = 0
        var failing = false
        var erased = false
        var state: ICloudSync.Account = .signedIn
        /// Calls CloudKit would have stopped the app for: awaited from
        /// inside a callback.
        var awaitedInside: [String] = []
        var sends = 0

        private func check(_ name: String) { if Callback.inside { awaitedInside.append(name) } }

        /// iCloud takes what is sent at once, as it nearly always does.
        /// False: still on its way, or refused, as the test then says.
        var accepts = true
        func save(_ keys: [String]) {
            saved += keys
            if accepts { for key in keys { sync?.saved(key, fields: nil) } }
        }
        func delete(_ keys: [String]) { deleted += keys }
        func fetch() async throws {
            check("fetch")
            fetches += 1
            if failing { throw URLError(.notConnectedToInternet) }
            let incoming = cloud
            cloud = []
            sync?.fetched(incoming.map { ($0.key, $0.data, $0.at, nil) }, gone: gone)
            gone = []
        }
        func send() async throws { check("send"); sends += 1 }
        func eraseZone() async throws { check("eraseZone"); erased = true }
        var accountAsks = 0
        func account() async -> ICloudSync.Account { check("account"); accountAsks += 1; return state }
        func close() {}
    }

    /// This Mac: one or two spaces, their pins, bookmarks, four settings,
    /// open tabs.
    final class FakeMac: ICloudLocal {
        var deviceName = "Test Mac"
        var tabs: [DeviceTabs.Page] = []
        var spaceList: [Space] = [Space.first()]
        var pinList: [UUID: [PinDef]] = [:]
        var folderList: [UUID: [PinFolder]] = [:]
        var marks: [Bookmark] = []
        var shared = SharedSettings(engine: "google", custom: "", suggest: "", look: "system")
        var adopted: [String] = []
        var removedSpaces = false

        func openTabs() -> [DeviceTabs.Page] { tabs }
        var groupList: [DeviceTabs.Group]?
        func openGroups(for pages: [DeviceTabs.Page]) -> [DeviceTabs.Group]? { groupList }
        func spaces() -> [Space] { spaceList }
        func adopt(spaces: [Space], removing: Bool) { spaceList = spaces; removedSpaces = removing; adopted.append("spaces") }
        func pins(_ space: UUID) -> [PinDef] { pinList[space] ?? [] }
        func adopt(pins: [PinDef], space: UUID) { pinList[space] = pins; adopted.append("pins") }
        /// The pins it shows in every space.
        var everySpace: [PinDef] = []
        func pinsInEverySpace() -> [PinDef] { everySpace }
        func pinFolders(_ space: UUID) -> [PinFolder] { folderList[space] ?? [] }
        func adopt(pinFolders: [PinFolder], space: UUID) { folderList[space] = PinTree.sanitized(pinFolders); adopted.append("folders") }
        func bookmarks() -> [Bookmark] { marks }
        func adopt(bookmarks: [Bookmark]) { marks = bookmarks; adopted.append("bookmarks") }
        /// The lists kept before sync took something out of them, newest
        /// last, and whether they can be (a full disk).
        var kept: [[Bookmark]] = []
        var keeps = true
        func keep(_ bookmarks: [Bookmark], losing: [Bookmark]) -> Bool {
            if keeps { kept.append(bookmarks) }
            return keeps
        }
        func settings() -> SharedSettings { shared }
        func adopt(settings: SharedSettings) { shared = settings; adopted.append("settings") }
        /// Nil: still being read from its file.
        var places: [DeviceHistory.Place]? = []
        func history() -> [DeviceHistory.Place]? { places }
        /// Its lists are an older copy's: said once.
        var behind = false
        func misread() -> Bool { defer { behind = false }; return behind }
        /// How often its lists were copied before a merge, and whether they
        /// can be (a full disk).
        var copies = 0
        var copying = true
        func copyLists() -> Bool {
            if copying { copies += 1 }
            return copying
        }
    }

    private var defaults: UserDefaults!
    private var suite: String!

    override func setUp() {
        super.setUp()
        suite = "icloud-tests-\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suite)
    }

    override func tearDown() {
        defaults.removePersistentDomain(forName: suite)
        super.tearDown()
    }

    private func make(_ mac: FakeMac, _ engine: FakeEngine, available: Bool = true, defaults: UserDefaults? = nil) -> ICloudSync {
        let sync = ICloudSync(local: mac, defaults: defaults ?? self.defaults, file: nil, available: available) { owner, _ in
            engine.sync = owner
            return engine
        }
        engine.sync = sync
        return sync
    }

    /// On, and the first fetch done.
    private func joined(_ mac: FakeMac, _ engine: FakeEngine) async -> ICloudSync {
        let sync = make(mac, engine)
        sync.turnOn()
        await sync.join()
        XCTAssertTrue(sync.joined)
        return sync
    }

    private func json<T: Encodable>(_ value: T) -> Data { ICloudMerge.encode(value)! }
    private func text(_ data: Data?) -> String { data.map { String(decoding: $0, as: UTF8.self) } ?? "nil" }

    private let first = Space.firstID
    private func pin(_ letter: String, _ home: String, id: UUID = UUID()) -> PinDef {
        PinDef(id: id, letter: letter, home: home, title: letter)
    }

    // MARK: - the shapes, as the iPhone writes and reads them

    /// The iPhone's own types (Sources/Sync.swift there), field for field.
    struct PhonePin: Codable, Equatable { var id: UUID; var letter: String; var home: String; var title: String; var name: String? }
    struct PhoneBookmark: Codable, Equatable { var id: UUID; var title: String; var url: String?; var children: [PhoneBookmark]? }
    struct PhoneSpace: Codable, Equatable { var id: UUID; var name: String; var icon: String? }

    func testTheIPhonesJSONReadsHere() throws {
        // As the iPhone writes them: sorted keys, dates as seconds since 2001.
        let pins = #"[{"home":"https://mail.example.com/","id":"6B1F3C1E-6A57-4C77-9E2B-1D6E0E7B9C01","letter":"m","name":"Mail","title":"Inbox"}]"#
        let decoded = try JSONDecoder().decode([PinDef].self, from: Data(pins.utf8))
        XCTAssertEqual(decoded.first?.home, "https://mail.example.com/")
        XCTAssertEqual(decoded.first?.name, "Mail")
        XCTAssertNil(decoded.first?.listed)
        XCTAssertNil(decoded.first?.folder)

        let marks = #"[{"children":[{"id":"0B9C3F57-36A4-4B7B-9C9F-4E0B3F1D2A11","title":"Docs","url":"https://docs.example.com/"}],"id":"3E1E5D7A-0C4B-4E2B-8F11-2A0C0F3D4B22","title":"Work"},{"id":"9D1C2B3A-4E5F-4A6B-8C7D-0E1F2A3B4C33","title":"News","url":"https://news.example.com/","extra":true}]"#
        let tree = try JSONDecoder().decode([Bookmark].self, from: Data(marks.utf8))
        XCTAssertTrue(tree[0].isFolder)
        XCTAssertEqual(tree[0].children?.first?.url, "https://docs.example.com/")
        XCTAssertEqual(tree[1].url, "https://news.example.com/", "unknown keys are ignored")

        let device = #"{"at":785000000.5,"name":"iPhone","platform":"ios","tabs":[{"title":"Example","url":"https://example.com/"}]}"#
        let tabs = try JSONDecoder().decode(DeviceTabs.self, from: Data(device.utf8))
        XCTAssertEqual(tabs.at, Date(timeIntervalSinceReferenceDate: 785000000.5))
        XCTAssertEqual(tabs.platform, "ios")
        XCTAssertEqual(tabs.tabs, [DeviceTabs.Page(url: "https://example.com/", title: "Example")])

        let settings = try JSONDecoder().decode(SharedSettings.self, from: Data(#"{"look":"dark"}"#.utf8))
        XCTAssertEqual(settings, SharedSettings(engine: nil, custom: nil, look: "dark"), "missing optional keys are nil")
    }

    func testWhatTheMacWritesReadsOnTheIPhone() throws {
        let def = PinDef(id: UUID(), letter: "g", home: "https://github.com/", title: "GitHub", name: nil)
        let back = try JSONDecoder().decode([PhonePin].self, from: json([def]))
        XCTAssertEqual(back, [PhonePin(id: def.id, letter: "g", home: "https://github.com/", title: "GitHub", name: nil)])
        XCTAssertFalse(text(json([def])).contains("listed"), "a pin with no row or folder writes neither")

        let mark = Bookmark.folder("Work", [Bookmark.site("Docs", URL(string: "https://docs.example.com/")!)])
        let phone = try JSONDecoder().decode([PhoneBookmark].self, from: json([mark]))
        XCTAssertEqual(phone.first?.children?.first?.url, "https://docs.example.com/")
        XCTAssertNil(phone.first?.url)

        var space = Space(id: UUID(), name: "Work", colour: 3, icon: "briefcase")
        space.downloads = "/Users/someone/Downloads/Work"
        let up = json([ICloudMerge.forCloud(space)])
        XCTAssertFalse(text(up).contains("downloads"), "a space's downloads folder is this Mac's")
        XCTAssertEqual(try JSONDecoder().decode([PhoneSpace].self, from: up), [PhoneSpace(id: space.id, name: "Work", icon: "briefcase")])

        let tabs = DeviceTabs(name: "Mac", platform: "macos", at: Date(timeIntervalSinceReferenceDate: 100), tabs: [])
        XCTAssertEqual(text(json(tabs)), #"{"at":100,"name":"Mac","platform":"macos","tabs":[]}"#)
        XCTAssertEqual(Space.firstID.uuidString, "00000000-0000-0000-0000-000000000001")
    }

    func testOnlyTheFourSettingsGo() throws {
        let data = json(SharedSettings(engine: "duckduckgo", custom: "https://x.example/?q=%s",
                                       suggest: "https://suggest.example/complete?q=%s", look: "dark"))
        let keys = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any]).keys.sorted()
        XCTAssertEqual(keys, ["custom", "engine", "look", "suggest"])
        // Values this build doesn't know are passed over, not guessed at.
        let prefs = Shared.prefs
        let engine = prefs.engine, look = prefs.look, suggest = prefs.customSuggest
        defer { prefs.customSuggest = suggest }
        ICloudMerge.apply(SharedSettings(engine: "altavista", custom: nil, suggest: "https://s.example/?q=%s",
                                         look: "sepia"), to: prefs)
        XCTAssertEqual(prefs.engine, engine)
        XCTAssertEqual(prefs.look, look)
        XCTAssertEqual(prefs.customSuggest, "https://s.example/?q=%s")
    }

    func testASuggestionsAddressComesAndGoesWithTheSettings() {
        let prefs = Shared.prefs
        let was = prefs.customSuggest
        defer { prefs.customSuggest = was }
        ICloudMerge.apply(SharedSettings(engine: nil, custom: nil, suggest: "https://s.example/?q=%s", look: nil), to: prefs)
        XCTAssertEqual(prefs.customSuggest, "https://s.example/?q=%s")
        ICloudMerge.apply(SharedSettings(engine: nil, custom: nil, suggest: "", look: nil), to: prefs)
        XCTAssertEqual(prefs.customSuggest, "", "an empty address clears it")
        prefs.customSuggest = "https://kept.example/?q=%s"
        ICloudMerge.apply(SharedSettings(engine: nil, custom: nil, suggest: nil, look: nil), to: prefs)
        XCTAssertEqual(prefs.customSuggest, "https://kept.example/?q=%s", "a record without one leaves it as it was")
    }

    // MARK: - SYNC.md's examples, as written there (its "…" ids made whole)

    private static let examples: [(key: String, json: String)] = [
        ("device.6F1C0000-0000-4000-8000-000000000001",
         #"{"at":785164000,"name":"iPhone","platform":"ios","tabs":[{"title":"Example Domain","url":"https://example.com/"}]}"#),
        ("pins.00000000-0000-0000-0000-000000000001",
         #"[{"home":"https://mail.google.com/","id":"0E4B0000-0000-4000-8000-000000000002","letter":"M","title":"Inbox"},"#
         + #"{"folder":"F0F00000-0000-4000-8000-000000000003","home":"https://github.com/","id":"7A2D0000-0000-4000-8000-000000000004","letter":"G","listed":true,"title":"GitHub"}]"#),
        ("bookmarks",
         #"[{"id":"B0000000-0000-4000-8000-000000000005","title":"Reading","children":[{"id":"B0000000-0000-4000-8000-000000000006","title":"Example","url":"https://example.com/"}]},"#
         + #"{"id":"B0000000-0000-4000-8000-000000000007","title":"Office Commun","url":"https://officecommun.com/"}]"#),
        ("spaces",
         #"[{"id":"00000000-0000-0000-0000-000000000001","name":"Personal","colour":0,"icon":"house"},"#
         + #"{"id":"5BAC0000-0000-4000-8000-000000000008","name":"Work","colour":3,"icon":"briefcase"}]"#),
        ("settings", #"{"custom":"","engine":"duckduckgo","look":"system","suggest":""}"#),
    ]

    private func object(_ data: Data?) -> NSObject? {
        data.flatMap { try? JSONSerialization.jsonObject(with: $0) as? NSObject }
    }

    /// Each example decodes into the Mac's own type, and the Mac writes it
    /// back as the same JSON: no field lost, none added, none changed.
    func testEveryExampleRoundTrips() throws {
        for (key, text) in Self.examples {
            let data = Data(text.utf8)
            let written: Data?
            switch key {
            case _ where key.hasPrefix("device."):
                written = ICloudMerge.outgoing(try JSONDecoder().decode(DeviceTabs.self, from: data), over: nil, shape: .device)
            case _ where key.hasPrefix("pins."):
                written = ICloudMerge.outgoing(try JSONDecoder().decode([PinDef].self, from: data), over: nil, shape: .pins)
            case "bookmarks":
                written = ICloudMerge.outgoing(try JSONDecoder().decode([Bookmark].self, from: data), over: nil, shape: .bookmarks)
            case "spaces":
                written = ICloudMerge.outgoing(try JSONDecoder().decode([Space].self, from: data).map(ICloudMerge.forCloud), over: nil, shape: .spaces)
            default:
                written = ICloudMerge.outgoing(try JSONDecoder().decode(SharedSettings.self, from: data), over: nil, shape: .settings)
            }
            XCTAssertNotNil(object(data), key)
            XCTAssertNotNil(object(written), key)
            XCTAssertEqual(object(written), object(data), key)
        }
    }

    /// What each example says, read by the Mac.
    func testEveryExampleReadsAsItSays() throws {
        let get = { (key: String) in Data(Self.examples.first { $0.key == key || $0.key.hasPrefix(key) }!.json.utf8) }
        let device = try JSONDecoder().decode(DeviceTabs.self, from: get("device."))
        XCTAssertEqual(device.at, Date(timeIntervalSinceReferenceDate: 785164000))
        XCTAssertEqual(device.platform, "ios")
        XCTAssertEqual(device.tabs, [DeviceTabs.Page(url: "https://example.com/", title: "Example Domain")])

        let pins = try JSONDecoder().decode([PinDef].self, from: get("pins."))
        XCTAssertEqual(pins.map(\.letter), ["M", "G"])
        XCTAssertNil(pins[0].name, "a pin with no name has no name key")
        XCTAssertNil(pins[0].listed)
        XCTAssertEqual(pins[1].listed, true)
        XCTAssertEqual(pins[1].folder, UUID(uuidString: "F0F00000-0000-4000-8000-000000000003"))

        let marks = try JSONDecoder().decode([Bookmark].self, from: get("bookmarks"))
        XCTAssertTrue(marks[0].isFolder)
        XCTAssertEqual(marks[0].children?.first?.url, "https://example.com/")
        XCTAssertEqual(marks[1].url, "https://officecommun.com/")

        let spaces = try JSONDecoder().decode([Space].self, from: get("spaces"))
        XCTAssertTrue(spaces[0].isFirst)
        XCTAssertEqual(spaces[1].colour, 3)
        XCTAssertEqual(spaces[1].icon, "briefcase")

        let settings = try JSONDecoder().decode(SharedSettings.self, from: get("settings"))
        XCTAssertEqual(settings, SharedSettings(engine: "duckduckgo", custom: "", suggest: "", look: "system"))
        XCTAssertNotNil(Engine(rawValue: settings.engine!))
        XCTAssertNotNil(Look(rawValue: settings.look!))
    }

    /// SYNC.md's engine and look values are exactly the Mac's.
    func testEngineAndLookValuesMatchTheContract() {
        XCTAssertEqual(Engine.allCases.map(\.rawValue), ["google", "duckduckgo", "bing", "ecosia", "startpage", "kagi", "brave", "qwant", "custom"])
        XCTAssertEqual(Look.allCases.map(\.rawValue), ["light", "dark", "system"])
    }

    // MARK: - fields this Mac doesn't know ride along

    /// The fields the merge treats as the Mac's own are exactly what its
    /// types write with everything set: a field added to one of them can't
    /// be mistaken for someone else's.
    func testKnownFieldsAreTheTypesOwn() throws {
        func keys<T: Encodable>(_ value: T) throws -> Set<String> {
            let object = try JSONSerialization.jsonObject(with: ICloudMerge.encode(value)!)
            return Set(((object as? [String: Any]) ?? [:]).keys)
        }
        let pin = PinDef(id: UUID(), letter: "a", home: "h", title: "t", name: "n", listed: true, folder: UUID(), pair: UUID(),
                         stacked: true, pairName: "s")
        XCTAssertEqual(try keys(pin), ICloudMerge.known[.pins])
        let mark = Bookmark(title: "t", url: "u", children: [])
        XCTAssertEqual(try keys(mark), ICloudMerge.known[.bookmarks])
        var space = Space(id: UUID(), name: "n", colour: 1, icon: "i", sharesSignIns: true, downloads: "/d", profile: UUID())
        space.gradient = SpaceGradient(colours: ["#000000", "#FFFFFF"])
        space.strength = .vivid
        space.dial = SpaceStrength(0.9)
        space.ownColour = "#336699"
        space.grain = SpaceGrain(0.6)
        space.appearance = .dark
        XCTAssertEqual(try keys(space), ICloudMerge.known[.spaces])
        XCTAssertEqual(try keys(SharedSettings(engine: "e", custom: "c", suggest: "s", look: "l")),
                       ICloudMerge.known[.settings])
        let folder = ICloudMerge.CloudFolder(id: UUID(), name: "n", parent: UUID(), feed: URL(string: "https://f.example/feed"),
                                             pinsAbove: [UUID()])
        XCTAssertEqual(try keys(folder), ICloudMerge.known[.folders])
    }

    func testFieldsTheMacDoesntKnowSurviveItsWrite() async throws {
        let mac = FakeMac(), engine = FakeEngine()
        let sync = await joined(mac, engine)
        let id = UUID()
        // Another device's pin, with a field from a newer Search.
        let theirs = #"[{"home":"https://a.example/","id":"\#(id.uuidString)","letter":"A","title":"A","glow":{"hue":3}}]"#
        sync.arrived("pins.\(first.uuidString)", data: Data(theirs.utf8), at: Date(), fields: nil)
        engine.saved = []
        sync.publish()
        XCTAssertEqual(engine.saved, [], "read and unchanged: nothing goes up, unknown field and all")
        // The Mac renames it: its own field changes, the other rides along.
        mac.pinList[first]![0].name = "Alpha"
        sync.publish()
        XCTAssertEqual(engine.saved, ["pins.\(first.uuidString)"])
        let sent = try XCTUnwrap(object(sync.outgoing("pins.\(first.uuidString)")?.data) as? [[String: Any]])
        XCTAssertEqual(sent.first?["name"] as? String, "Alpha")
        XCTAssertEqual((sent.first?["glow"] as? [String: Any])?["hue"] as? Int, 3)
        // A field the Mac owns, cleared here, is cleared there.
        mac.pinList[first]![0].name = nil
        sync.publish()
        let again = try XCTUnwrap(object(sync.outgoing("pins.\(first.uuidString)")?.data) as? [[String: Any]])
        XCTAssertNil(again.first?["name"])
        XCTAssertNotNil(again.first?["glow"])
    }

    func testUnknownFieldsRideAlongInBookmarksSpacesAndSettings() throws {
        let folder = UUID(), site = UUID(), space = UUID()
        let marks = #"[{"id":"\#(folder.uuidString)","title":"F","colour":"red","children":[{"id":"\#(site.uuidString)","title":"S","url":"https://s.example/","tags":["x"]}]}]"#
        var tree = try JSONDecoder().decode([Bookmark].self, from: Data(marks.utf8))
        tree[0].children![0].title = "Site"
        let outMarks = try XCTUnwrap(object(ICloudMerge.outgoing(tree, over: ICloudMerge.canonical(Data(marks.utf8)), shape: .bookmarks)) as? [[String: Any]])
        XCTAssertEqual(outMarks[0]["colour"] as? String, "red")
        let child = (outMarks[0]["children"] as? [[String: Any]])?.first
        XCTAssertEqual(child?["title"] as? String, "Site")
        XCTAssertEqual(child?["tags"] as? [String], ["x"])

        let spaces = #"[{"id":"\#(space.uuidString)","name":"W","colour":2,"wallpaper":"dunes"}]"#
        var list = try JSONDecoder().decode([Space].self, from: Data(spaces.utf8))
        list[0].name = "Work"
        let outSpaces = try XCTUnwrap(object(ICloudMerge.outgoing(list, over: ICloudMerge.canonical(Data(spaces.utf8)), shape: .spaces)) as? [[String: Any]])
        XCTAssertEqual(outSpaces[0]["name"] as? String, "Work")
        XCTAssertEqual(outSpaces[0]["wallpaper"] as? String, "dunes")

        let settings = #"{"engine":"kagi","look":"dark","zoom":1.25}"#
        let outSettings = try XCTUnwrap(object(ICloudMerge.outgoing(SharedSettings(engine: "bing", custom: "", look: "dark"),
                                                                     over: ICloudMerge.canonical(Data(settings.utf8)), shape: .settings)) as? [String: Any])
        XCTAssertEqual(outSettings["engine"] as? String, "bing")
        XCTAssertEqual(outSettings["zoom"] as? Double, 1.25)
    }

    // MARK: - open tabs

    func testPrivatePinnedAndOtherTabsNeverGo() {
        let pages = ICloudMerge.pages([
            (url: URL(string: "https://a.example/"), title: "A", shy: false, pinned: false),
            (url: URL(string: "https://secret.example/"), title: "Private", shy: true, pinned: false),
            (url: URL(string: "https://pinned.example/"), title: "Pinned", shy: false, pinned: true),
            (url: URL(string: "file:///Users/someone/notes.html"), title: "File", shy: false, pinned: false),
            (url: URL(string: "about:blank"), title: "", shy: false, pinned: false),
            (url: nil, title: "Nothing yet", shy: false, pinned: false),
            (url: URL(string: "http://b.example/"), title: "B", shy: false, pinned: false),
            (url: URL(string: "https://a.example/"), title: "A again", shy: false, pinned: false),
        ])
        XCTAssertEqual(pages, [DeviceTabs.Page(url: "https://a.example/", title: "A"),
                               DeviceTabs.Page(url: "http://b.example/", title: "B")])
    }

    func testTabsGoUpOnlyWhenTheListChanges() async {
        let mac = FakeMac(), engine = FakeEngine()
        mac.tabs = [DeviceTabs.Page(url: "https://a.example/", title: "A")]
        let sync = await joined(mac, engine)
        XCTAssertTrue(engine.saved.contains(sync.ledger.deviceKey))
        engine.saved = []
        sync.publish()
        sync.publish()
        XCTAssertEqual(engine.saved, [], "the same tabs a moment later are not a change")
        mac.tabs.append(DeviceTabs.Page(url: "https://b.example/", title: "B"))
        sync.publish()
        XCTAssertEqual(engine.saved, [sync.ledger.deviceKey])
    }

    func testOtherDevicesTabsShowAndOurOwnRecordIsNotOneOfThem() async {
        let mac = FakeMac(), engine = FakeEngine()
        let sync = await joined(mac, engine)
        let phone = DeviceTabs(name: "iPhone", platform: "ios", at: Date(),
                               tabs: [DeviceTabs.Page(url: "https://recipes.example/soup", title: "Leek soup")])
        sync.arrived("device.PHONE-1", data: json(phone), at: Date(), fields: nil)
        sync.arrived(sync.ledger.deviceKey, data: json(DeviceTabs(name: "x", platform: "macos", at: Date(), tabs: [])), at: .distantPast, fields: nil)
        XCTAssertEqual(sync.others.keys.sorted(), ["PHONE-1"])
        XCTAssertEqual(sync.offers(for: "soup").map(\.url.absoluteString), ["https://recipes.example/soup"])
        XCTAssertEqual(sync.offers(for: "soup").first?.kind, .elsewhere)
        XCTAssertEqual(sync.offers(for: "s"), [], "one letter is too little to go looking")
        sync.removed("device.PHONE-1")
        XCTAssertTrue(sync.others.isEmpty)
    }

    // MARK: - history (#665)

    private func place(_ url: String, _ title: String, count: Int = 1, ago: TimeInterval = 60) -> DeviceHistory.Place {
        DeviceHistory.Place(url: url, title: title, count: count, last: Date(timeIntervalSinceNow: -ago))
    }

    func testThisMacsHistoryGoesUpAtItsPaceAndOnlyWhenItChanged() async {
        let mac = FakeMac(), engine = FakeEngine()
        mac.places = [place("https://a.example/", "A")]
        let sync = await joined(mac, engine)
        let key = sync.ledger.historyKey
        XCTAssertTrue(engine.saved.contains(key), "the first goes up with the join")
        let sent = sync.ledger.values[key].flatMap { ICloudMerge.decode(DeviceHistory.self, $0) }
        XCTAssertEqual(sent?.places.map(\.url), mac.places?.map(\.url))
        XCTAssertEqual(sent?.name, "Test Mac")
        engine.saved = []
        mac.places?.insert(place("https://b.example/", "B", ago: 1), at: 0)
        sync.publish()
        XCTAssertEqual(engine.saved, [], "a page visited a moment later waits for the pace")
        sync.historyPace = 0
        sync.publish()
        XCTAssertEqual(engine.saved, [key])
        engine.saved = []
        sync.publish()
        XCTAssertEqual(engine.saved, [], "the same places again are not a change")
    }

    func testNoHistoryGoesUpWhileItIsBeingReadOrWhenThereIsNone() async {
        let mac = FakeMac(), engine = FakeEngine()
        mac.places = nil
        let sync = await joined(mac, engine)
        sync.historyPace = 0
        XCTAssertFalse(engine.saved.contains(sync.ledger.historyKey))
        mac.places = []
        sync.publish()
        XCTAssertFalse(engine.saved.contains(sync.ledger.historyKey), "none, and never was: nothing to send")
    }

    func testOnlyTheNewestPlacesGoAndLongOnesAreCut() {
        let many = (0..<(DeviceHistory.limit + 20)).map { place("https://\($0).example/", "\($0)", ago: Double($0)) }
        let long = place("https://x.example/" + String(repeating: "a", count: 3000), "Long")
        let wordy = place("https://wordy.example/", String(repeating: "w", count: 500), ago: 0)
        let out = DeviceHistory.trimmed(many + [long, wordy])
        XCTAssertEqual(out.count, DeviceHistory.limit)
        XCTAssertEqual(out.first?.url, "https://wordy.example/")
        XCTAssertEqual(out.first?.title.count, 300)
        XCTAssertFalse(out.contains { $0.url == long.url })
        XCTAssertEqual(out.last?.url, "https://\(DeviceHistory.limit - 2).example/")
    }

    func testAnotherDevicesHistoryIsOfferedAndOurOwnIsNot() async {
        let mac = FakeMac(), engine = FakeEngine()
        let sync = await joined(mac, engine)
        let other = DeviceHistory(name: "Studio Mac", at: Date(), places: [
            place("https://recipes.example/soup", "Leek soup"),
            place("https://soupsite.example/", "Soups", count: 9),
        ])
        sync.arrived("history.MAC-2", data: json(other), at: Date(), fields: nil)
        sync.arrived(sync.ledger.historyKey, data: json(DeviceHistory(name: "x", at: Date(), places: [place("https://mine.example/soup", "Mine")])),
                     at: .distantPast, fields: nil)
        XCTAssertEqual(sync.othersHistory.keys.sorted(), ["MAC-2"])
        let offers = sync.historyOffers(for: "soup")
        XCTAssertEqual(offers.map(\.url.absoluteString), ["https://soupsite.example/", "https://recipes.example/soup"],
                       "a site's name typed from its start first")
        XCTAssertEqual(offers.first?.kind, .elsewhere)
        XCTAssertEqual(offers.first?.title, "Visited on Studio Mac")
        XCTAssertEqual(sync.historyOffers(for: "soup", limit: 1).count, 1)
        XCTAssertEqual(sync.historyOffers(for: "s"), [], "one letter is too little to go looking")
        sync.removed("history.MAC-2")
        XCTAssertTrue(sync.othersHistory.isEmpty)
    }

    /// A Mac from before an address with a last slash and one without were
    /// one page sends both: one row of them here.
    func testAPageAnotherDeviceSentTwiceIsOneRow() async {
        let mac = FakeMac(), engine = FakeEngine()
        let sync = await joined(mac, engine)
        let other = DeviceHistory(name: "Studio Mac", at: Date(), places: [
            place("https://recipes.example/soup/", "Leek soup"),
            place("https://recipes.example/soup", "Leek soup", ago: 60),
        ])
        sync.arrived("history.MAC-2", data: json(other), at: Date(), fields: nil)
        XCTAssertEqual(sync.historyOffers(for: "soup").map(\.url.absoluteString), ["https://recipes.example/soup/"])
    }

    func testClearingHistoryGoesUpAtOnceAndHidesTheOthersPlacesFromThen() async {
        let mac = FakeMac(), engine = FakeEngine()
        mac.places = [place("https://a.example/", "A")]
        let sync = await joined(mac, engine)
        let other = DeviceHistory(name: "Studio Mac", at: Date(), places: [
            place("https://soup.example/today", "Today's soup", ago: 600),
            place("https://soup.example/old", "Old soup", ago: 86_400 * 3),
        ])
        sync.arrived("history.MAC-2", data: json(other), at: Date(), fields: nil)
        engine.saved = []
        // Clear History, "the last hour": this Mac's places go, and so does
        // what the other Mac visited in that hour, here.
        mac.places = []
        sync.historyCleared(since: Date(timeIntervalSinceNow: -3600))
        sync.publish()
        XCTAssertEqual(engine.saved, [sync.ledger.historyKey], "within the pace, a clearing goes at once")
        let sent = sync.ledger.values[sync.ledger.historyKey].flatMap { ICloudMerge.decode(DeviceHistory.self, $0) }
        XCTAssertEqual(sent?.places, [], "cleared here, cleared from the record")
        XCTAssertEqual(sync.historyOffers(for: "soup").map(\.url.absoluteString), ["https://soup.example/old"])
        // A place the other Mac visits after the clearing is offered again.
        var later = other
        later.places.insert(place("https://soup.example/new", "New soup", ago: 0), at: 0)
        sync.arrived("history.MAC-2", data: json(later), at: Date(), fields: nil)
        XCTAssertTrue(sync.historyOffers(for: "soup").map(\.url.absoluteString).contains("https://soup.example/new"))
    }

    func testTurningOffTakesThisMacsHistoryAwayToo() async {
        let mac = FakeMac(), engine = FakeEngine()
        mac.places = [place("https://a.example/", "A")]
        let sync = await joined(mac, engine)
        sync.arrived("history.MAC-2", data: json(DeviceHistory(name: "M", at: Date(), places: [place("https://b.example/", "B")])),
                     at: Date(), fields: nil)
        let keys = [sync.ledger.deviceKey, sync.ledger.historyKey]
        sync.turnOff()
        XCTAssertEqual(engine.deleted, keys)
        XCTAssertTrue(sync.othersHistory.isEmpty)
    }

    // MARK: - tab groups with the open tabs (idea 1093)

    func testTabGroupsGoUpWithTheirTabsInOrder() throws {
        let work = TabGroup(id: UUID(), name: "Work", collapsed: true, colour: 3)
        let read = TabGroup(id: UUID(), name: "Read", collapsed: false)
        let unused = TabGroup(id: UUID(), name: "Empty", collapsed: false)
        let pages = ICloudMerge.pages([
            (url: URL(string: "https://b.example/"), title: "B", shy: false, pinned: false, group: read.id),
            (url: URL(string: "https://a.example/"), title: "A", shy: false, pinned: false, group: work.id),
            (url: URL(string: "https://secret.example/"), title: "Private", shy: true, pinned: false, group: work.id),
            (url: URL(string: "https://c.example/"), title: "C", shy: false, pinned: false, group: work.id),
            (url: URL(string: "https://d.example/"), title: "D", shy: false, pinned: false, group: nil),
        ])
        XCTAssertEqual(pages.map(\.group), [read.id, work.id, work.id, nil], "a private tab never goes, grouped or not")
        let groups = try XCTUnwrap(ICloudMerge.groups([work, read, unused, work], for: pages))
        XCTAssertEqual(groups, [DeviceTabs.Group(id: read.id, name: "Read", colour: nil, collapsed: nil),
                                DeviceTabs.Group(id: work.id, name: "Work", colour: 3, collapsed: true)],
                       "in the order the tabs name them, once each, none left empty")
        XCTAssertNil(ICloudMerge.groups([work], for: [DeviceTabs.Page(url: "https://x.example/", title: "X")]))
    }

    func testWithoutGroupsTheRecordIsTheJSONItAlwaysWas() throws {
        let tabs = DeviceTabs(name: "Mac", platform: "macos", at: Date(timeIntervalSinceReferenceDate: 100),
                              tabs: [DeviceTabs.Page(url: "https://a.example/", title: "A")])
        let out = text(ICloudMerge.outgoing(tabs, over: nil, shape: .device))
        XCTAssertEqual(out, #"{"at":100,"name":"Mac","platform":"macos","tabs":[{"title":"A","url":"https://a.example/"}]}"#)
    }

    /// What a Search from before groups (and the iPhone) has: the old shape.
    struct OldDeviceTabs: Codable, Equatable {
        struct Page: Codable, Equatable { var url: String; var title: String }
        var name: String; var platform: String; var at: Date; var tabs: [Page]
    }

    func testGroupsGoFromOneMacToAnotherAndAnOlderOneStillReadsTheTabs() async throws {
        // This Mac: two groups and a loose tab.
        let work = UUID(), read = UUID()
        let a = FakeMac(), cloudA = FakeEngine()
        a.deviceName = "Studio"
        a.tabs = [DeviceTabs.Page(url: "https://w1.example/", title: "W1", group: work),
                  DeviceTabs.Page(url: "https://w2.example/", title: "W2", group: work),
                  DeviceTabs.Page(url: "https://r1.example/", title: "R1", group: read),
                  DeviceTabs.Page(url: "https://loose.example/", title: "Loose")]
        a.groupList = [DeviceTabs.Group(id: work, name: "Work", colour: 2, collapsed: true),
                       DeviceTabs.Group(id: read, name: "Read")]
        let syncA = await joined(a, cloudA)
        let sent = try XCTUnwrap(syncA.outgoing(syncA.ledger.deviceKey)?.data)

        // The other Mac fetches it.
        let b = FakeMac(), cloudB = FakeEngine()
        let otherSuite = "icloud-tests-\(UUID().uuidString)"
        let otherDefaults = try XCTUnwrap(UserDefaults(suiteName: otherSuite))
        defer { otherDefaults.removePersistentDomain(forName: otherSuite) }
        let syncB = make(b, cloudB, defaults: otherDefaults)
        syncB.turnOn()
        await syncB.join()
        XCTAssertTrue(syncB.joined)
        XCTAssertNotEqual(syncB.ledger.deviceKey, syncA.ledger.deviceKey, "two devices")
        let id = String(syncA.ledger.deviceKey.dropFirst("device.".count))
        syncB.arrived(syncA.ledger.deviceKey, data: sent, at: Date(), fields: nil)
        let seen = try XCTUnwrap(syncB.others[id])
        let sections = seen.sections
        XCTAssertEqual(sections.map { $0.group?.name }, ["Work", "Read", nil])
        XCTAssertEqual(sections.map { $0.pages.map(\.title) }, [["W1", "W2"], ["R1"], ["Loose"]], "each group's tabs in order")
        XCTAssertEqual(sections[0].group?.colour, 2)
        XCTAssertEqual(sections[0].group?.collapsed, true)
        XCTAssertEqual(sections[1].group?.collapsed, nil, "open")

        // A Search from before groups, or the iPhone, reads the same record:
        // every tab, in one list.
        let old = try JSONDecoder().decode(OldDeviceTabs.self, from: sent)
        XCTAssertEqual(old.tabs.map(\.title), ["W1", "W2", "R1", "Loose"])
        // And its own record, without them, reads here as tabs in no group.
        let older = try JSONEncoder().encode(OldDeviceTabs(name: "Old Mac", platform: "macos", at: Date(),
                                                           tabs: [.init(url: "https://o.example/", title: "O")]))
        syncB.arrived("device.OLD", data: older, at: Date(), fields: nil)
        XCTAssertEqual(syncB.others["OLD"]?.sections.map { $0.group?.name }, [nil])

        // A group renamed, nothing else changed: it goes up again.
        cloudA.saved = []
        a.groupList?[1].name = "Reading"
        syncA.publish()
        XCTAssertEqual(cloudA.saved, [syncA.ledger.deviceKey])
        cloudA.saved = []
        syncA.publish()
        XCTAssertEqual(cloudA.saved, [], "the same groups a moment later are not a change")
        // A page naming a group the list doesn't have is in none.
        var stray = seen
        stray.groups = nil
        XCTAssertEqual(stray.sections.map { $0.pages.count }, [4])
    }

    // MARK: - joining

    func testNothingIsWrittenOverBeforeTheFirstFetch() async {
        let mac = FakeMac(), engine = FakeEngine()
        mac.pinList[first] = [pin("a", "https://a.example/")]
        engine.failing = true
        let sync = make(mac, engine)
        sync.turnOn()
        await sync.join()
        XCTAssertFalse(sync.joined, "a failed first fetch leaves it unjoined")
        sync.publish()
        XCTAssertEqual(engine.saved, [], "nothing goes up before iCloud has been read")
        // Arriving before the join is done: kept, not applied.
        sync.arrived("pins.\(first.uuidString)", data: json([pin("z", "https://z.example/")]), at: Date(), fields: nil)
        XCTAssertEqual(mac.adopted, [])
        XCTAssertNotNil(sync.problem)
    }

    func testJoiningMergesPinsAndBookmarksAndTakesICloudsSettings() async {
        let mac = FakeMac(), engine = FakeEngine()
        let shared = UUID()
        let theirs = [pin("m", "https://mail.example/", id: shared)]
        // Ours: one new, one the same page under another id, one the same id.
        mac.pinList[first] = [pin("n", "https://notes.example/"), pin("m", "https://mail.example/"),
                              pin("m", "https://mail.example/other", id: shared)]
        let theirMark = Bookmark.site("News", URL(string: "https://news.example/")!)
        mac.marks = [Bookmark.site("Mine", URL(string: "https://mine.example/")!),
                     Bookmark.site("News too", URL(string: "https://news.example/")!),
                     Bookmark.folder("Old", [Bookmark.site("News", URL(string: "https://news.example/")!)])]
        mac.shared = SharedSettings(engine: "google", custom: "", look: "light")
        let at = Date(timeIntervalSinceNow: -60)
        engine.cloud = [("pins.\(first.uuidString)", json(theirs), at),
                        ("bookmarks", json([theirMark]), at),
                        ("settings", json(SharedSettings(engine: "kagi", custom: "", look: "dark")), at)]
        let sync = await joined(mac, engine)

        XCTAssertEqual(mac.pins(first).map(\.home), ["https://mail.example/", "https://notes.example/"],
                       "iCloud's, then ours not already there by id or by address")
        XCTAssertEqual(mac.marks.map(\.title), ["News", "Mine"], "a folder with nothing new in it doesn't come along")
        XCTAssertEqual(mac.shared.look, "dark", "iCloud's settings win")
        XCTAssertEqual(mac.shared.engine, "kagi")
        // What changed goes up; iCloud's settings, taken as they were, don't.
        XCTAssertTrue(engine.saved.contains("pins.\(first.uuidString)"))
        XCTAssertTrue(engine.saved.contains("bookmarks"))
        XCTAssertFalse(engine.saved.contains("settings"))
        XCTAssertFalse(engine.saved.contains("spaces"), "the first space alone, untouched, is no list to send")
        XCTAssertTrue(engine.saved.contains(sync.ledger.deviceKey))
    }

    func testJoiningKeepsOurSpacesAndAddsTheirs() async {
        let mac = FakeMac(), engine = FakeEngine()
        let ours = Space(id: UUID(), name: "Ours", colour: 1)
        mac.spaceList = [Space.first(), ours]
        let theirs = Space(id: UUID(), name: "Theirs", colour: 2, icon: "book")
        let theirPins = [pin("r", "https://read.example/")]
        engine.cloud = [("spaces", json([Space.first(), theirs]), Date()),
                        ("pins.\(theirs.id.uuidString)", json(theirPins), Date())]
        _ = await joined(mac, engine)
        XCTAssertEqual(mac.spaceList.map(\.name), ["Personal", "Theirs", "Ours"])
        XCTAssertFalse(mac.removedSpaces, "joining takes nothing away")
        XCTAssertEqual(mac.pins(theirs.id), theirPins, "a new space's pins come with it")
    }

    // MARK: - after joining

    /// The spaces, the pins, their folders and the bookmarks aside, which
    /// are merged.
    func testLatestWinsRecordByRecord() async {
        let mac = FakeMac(), engine = FakeEngine()
        let sync = await joined(mac, engine)
        engine.saved = []
        func settings(_ look: String) -> Data { json(SharedSettings(engine: "google", custom: "", suggest: "", look: look)) }
        mac.shared.look = "light"
        sync.publish()
        XCTAssertEqual(engine.saved, ["settings"])
        engine.saved = []
        let ourAt = sync.ledger.at["settings"]!

        // Older than ours: ignored, and ours goes up again.
        sync.arrived("settings", data: settings("dark"), at: ourAt.addingTimeInterval(-10), fields: nil)
        XCTAssertEqual(mac.shared.look, "light")
        XCTAssertEqual(engine.saved, ["settings"])

        // Newer: taken.
        engine.saved = []
        sync.arrived("settings", data: settings("dark"), at: ourAt.addingTimeInterval(10), fields: nil)
        XCTAssertEqual(mac.shared.look, "dark")
        XCTAssertEqual(engine.saved, [])
    }

    func testNoEcho() async {
        let mac = FakeMac(), engine = FakeEngine()
        let sync = await joined(mac, engine)
        engine.saved = []
        let phone = [pin("p", "https://phone.example/")]
        // The same JSON with its keys in another order: the iPhone's.
        let reordered = Data(#"[{"title":"p","letter":"p","id":"\#(phone[0].id.uuidString)","home":"https://phone.example/"}]"#.utf8)
        sync.arrived("pins.\(first.uuidString)", data: reordered, at: Date(), fields: nil)
        sync.arrived("settings", data: json(SharedSettings(engine: "bing", custom: "", look: "dark")), at: Date(), fields: nil)
        XCTAssertEqual(mac.pins(first), phone)
        sync.publish()
        XCTAssertEqual(engine.saved, [], "what was just read is not sent back")
        sync.publish()
        XCTAssertEqual(engine.saved, [])
    }

    func testAnotherMacDeletingASpaceDeletesItHereButNeverTheFirst() async {
        let mac = FakeMac(), engine = FakeEngine()
        let work = Space(id: UUID(), name: "Work", colour: 1)
        let play = Space(id: UUID(), name: "Play", colour: 2)
        mac.spaceList = [Space.first(), work, play]
        let sync = await joined(mac, engine)
        sync.arrived("spaces", data: json([work]), at: Date(timeIntervalSinceNow: 5), fields: nil)
        XCTAssertTrue(mac.removedSpaces)
        XCTAssertEqual(mac.spaceList.map(\.id), [Space.firstID, work.id], "Play goes, the first space stays")
    }

    func testRowsAndPinFoldersSurviveAnIPhoneChange() async {
        let mac = FakeMac(), engine = FakeEngine()
        let folder = UUID()
        var row = pin("d", "https://docs.example/")
        row.listed = true
        row.folder = folder
        mac.pinList[first] = [row]
        let sync = await joined(mac, engine)
        engine.saved = []
        // The iPhone renames it; its PinDef knows no rows or folders.
        let phone = #"[{"home":"https://docs.example/","id":"\#(row.id.uuidString)","letter":"d","name":"Docs","title":"d"}]"#
        sync.arrived("pins.\(first.uuidString)", data: Data(phone.utf8), at: Date(timeIntervalSinceNow: 5), fields: nil)
        XCTAssertEqual(mac.pins(first).first?.name, "Docs")
        XCTAssertEqual(mac.pins(first).first?.listed, true)
        XCTAssertEqual(mac.pins(first).first?.folder, folder)
        // Another Mac taking it out of its row says so, and that is taken.
        var mine = mac.pins(first)[0]
        mine.listed = false
        mine.folder = nil
        sync.arrived("pins.\(first.uuidString)", data: json([mine]), at: Date(timeIntervalSinceNow: 10), fields: nil)
        XCTAssertEqual(mac.pins(first).first?.listed, false)
        XCTAssertNil(mac.pins(first).first?.folder)
    }

    func testAConflictKeepsTheNewer() async {
        let mac = FakeMac(), engine = FakeEngine()
        let sync = await joined(mac, engine)
        mac.shared.look = "light"
        sync.publish()
        engine.saved = []
        let ours = sync.ledger.at["settings"]!
        sync.conflict("settings", serverData: json(SharedSettings(engine: nil, custom: nil, look: "dark")),
                      serverAt: ours.addingTimeInterval(-5), fields: nil)
        XCTAssertEqual(engine.saved, ["settings"], "ours is newer: it goes up again")
        XCTAssertEqual(mac.shared.look, "light")
        engine.saved = []
        sync.conflict("settings", serverData: json(SharedSettings(engine: "google", custom: "", look: "dark")),
                      serverAt: ours.addingTimeInterval(5), fields: nil)
        XCTAssertEqual(mac.shared.look, "dark", "theirs is newer: it is taken")
        XCTAssertEqual(engine.saved, [])
    }

    // MARK: - "no pins" is only ever the last pin unpinned (issue 284)

    private func pinsKey(_ space: UUID) -> String { "pins.\(space.uuidString)" }

    /// A Mac with no pins sends no pin list: stamped as it joins, an empty
    /// one would be the latest, and win over pins another Mac made earlier
    /// and hadn't sent yet.
    func testAMacWithNoPinsWritesNoPinsRecord() async {
        let mac = FakeMac(), engine = FakeEngine()
        let sync = await joined(mac, engine)
        XCTAssertFalse(engine.saved.contains(pinsKey(first)), "no pins is not where a Mac starts")
        XCTAssertNil(sync.outgoing(pinsKey(first)))

        // Pinned on another Mac a minute before this one joined, in iCloud
        // only now: taken, not answered with none.
        engine.saved = []
        let theirs = [pin("a", "https://a.example/")]
        sync.arrived(pinsKey(first), data: json(theirs), at: Date(timeIntervalSinceNow: -60), fields: nil)
        XCTAssertEqual(mac.pins(first), theirs)
        XCTAssertEqual(engine.saved, [])
    }

    /// Two Macs turned on a moment apart, one with pins and one without
    /// (a new Mac beside the old one; both again after Delete Lun's data
    /// from iCloud): the one without reads iCloud before the other's pins
    /// are there. Each a whole ICloudSync over one folder standing for
    /// iCloud, where the latest stamp wins.
    func testAMacWithNoPinsNeverClearsAnotherMacsPins() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("icloud-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        var suites: [String] = []
        defer { for suite in suites { UserDefaults.standard.removePersistentDomain(forName: suite) } }
        func device(_ mac: FakeMac) -> (sync: ICloudSync, engine: ICloudFolderEngine) {
            let suite = "icloud-tests-\(UUID().uuidString)"
            suites.append(suite)
            let engine = ICloudFolderEngine(folder: folder)
            let sync = ICloudSync(local: mac, defaults: UserDefaults(suiteName: suite)!, file: nil, available: true) { owner, _ in
                engine.owner = owner
                return engine
            }
            return (sync, engine)
        }
        let old = FakeMac(), new = FakeMac()
        let pins = [pin("a", "https://a.example/"), pin("b", "https://b.example/")]
        old.pinList[first] = pins
        let a = device(old), b = device(new)

        a.sync.turnOn()
        await a.sync.join()
        // The new Mac joins before the old one's pins have reached iCloud,
        // and what it sends gets there first.
        b.sync.turnOn()
        await b.sync.join()
        b.engine.flush()
        a.engine.flush()
        for _ in 0..<2 {
            try await b.engine.fetch()
            b.engine.flush()
            try await a.engine.fetch()
            a.engine.flush()
        }
        XCTAssertEqual(old.pins(first), pins, "the Mac that had them still does")
        XCTAssertEqual(new.pins(first), pins, "and the new one has them too")
        a.sync.turnOff()
        b.sync.turnOff()
    }

    /// iCloud may hand a new space over before its pins: until they come,
    /// the space has none here, and that is not a list to send.
    func testASpaceThatComesBeforeItsPinsSendsNone() async {
        let mac = FakeMac(), engine = FakeEngine()
        let sync = await joined(mac, engine)
        engine.saved = []
        let work = Space(id: UUID(), name: "Work", colour: 2)
        sync.arrived("spaces", data: json([Space.first(), work]), at: Date(), fields: nil)
        XCTAssertTrue(mac.spaceList.contains { $0.id == work.id })
        sync.publish()
        XCTAssertFalse(engine.saved.contains(pinsKey(work.id)))

        let theirs = [pin("w", "https://work.example/")]
        sync.arrived(pinsKey(work.id), data: json(theirs), at: Date(timeIntervalSinceNow: -30), fields: nil)
        XCTAssertEqual(mac.pins(work.id), theirs)
        XCTAssertFalse(engine.saved.contains(pinsKey(work.id)))
    }

    /// A pin list a newer Lun wrote and this one can't read is left as it
    /// is, not written over with none.
    func testAPinListThisBuildCantReadIsNotWrittenOverWithNone() async {
        let mac = FakeMac(), engine = FakeEngine()
        engine.cloud = [(pinsKey(first), Data(#"{"pins":"another shape"}"#.utf8), Date(timeIntervalSinceNow: -60))]
        let sync = await joined(mac, engine)
        XCTAssertFalse(engine.saved.contains(pinsKey(first)))
        XCTAssertNil(sync.outgoing(pinsKey(first)))
    }

    /// A relaunch that finds no pins where the last list read has some:
    /// pins.json didn't read, or was replaced by an empty one. Nobody
    /// unpinned them, so they come back from that list rather than go up
    /// as none, stamped now, over what another Mac pinned meanwhile.
    func testPinsThatCouldNotBeReadComeBackAndNoneIsNotSent() async throws {
        let kept = [pin("a", "https://a.example/"), pin("b", "https://b.example/")]
        var saved = ICloudLedger()
        saved.joined = true
        saved.folders = true
        saved.values[pinsKey(first)] = ICloudMerge.canonical(json(kept))
        saved.at[pinsKey(first)] = Date(timeIntervalSinceNow: -3600)
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("icloud-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: file) }
        try JSONEncoder().encode(saved).write(to: file)

        let mac = FakeMac(), engine = FakeEngine()
        // Pinned on another Mac while this one was quit.
        let newer = kept + [pin("c", "https://c.example/")]
        engine.cloud = [(pinsKey(first), json(newer), Date(timeIntervalSinceNow: -600))]
        defaults.set(true, forKey: ICloudSync.onKey)
        let sync = ICloudSync(local: mac, defaults: defaults, file: file, available: true) { owner, _ in
            engine.sync = owner
            return engine
        }
        sync.start()
        XCTAssertEqual(mac.pins(first), kept, "back before a window is drawn or anything is sent")
        await until { engine.fetches > 0 && mac.pins(first).count == 3 }
        XCTAssertEqual(mac.pins(first), newer, "and what was pinned elsewhere meanwhile is taken")
        XCTAssertFalse(engine.saved.contains(pinsKey(first)))
        sync.turnOff()
    }

    /// The last pin unpinned here is the one "no pins" that goes up:
    /// over a list this Mac wrote, and over one it read.
    func testUnpinningTheLastPinGoesUp() async {
        let mac = FakeMac(), engine = FakeEngine()
        mac.pinList[first] = [pin("a", "https://a.example/")]
        let sync = await joined(mac, engine)
        engine.saved = []
        mac.pinList[first] = []
        sync.publish()
        XCTAssertEqual(engine.saved, [pinsKey(first)])
        XCTAssertEqual(text(sync.outgoing(pinsKey(first))?.data), "[]")

        engine.saved = []
        sync.arrived(pinsKey(first), data: json([pin("p", "https://phone.example/")]), at: Date(timeIntervalSinceNow: 5), fields: nil)
        XCTAssertEqual(mac.pins(first).count, 1)
        mac.pinList[first] = []
        sync.publish()
        XCTAssertEqual(engine.saved, [pinsKey(first)])
        XCTAssertEqual(text(sync.outgoing(pinsKey(first))?.data), "[]")
    }

    // MARK: - "nothing" is never where a Mac starts, for any record (issue 130)

    /// The ledger of a Mac that joined and last read or wrote `values` an
    /// hour ago, on disk.
    private func keptLedger(_ values: [String: Data]) throws -> URL {
        var saved = ICloudLedger()
        saved.joined = true
        saved.folders = true
        for (key, value) in values {
            saved.values[key] = ICloudMerge.canonical(value)
            saved.at[key] = Date(timeIntervalSinceNow: -3600)
        }
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("icloud-\(UUID().uuidString).json")
        addTeardownBlock { try? FileManager.default.removeItem(at: file) }
        try JSONEncoder().encode(saved).write(to: file)
        return file
    }

    /// A Mac launched with sync on and that ledger.
    private func launched(_ mac: FakeMac, _ engine: FakeEngine, ledger file: URL) -> ICloudSync {
        defaults.set(true, forKey: ICloudSync.onKey)
        let sync = ICloudSync(local: mac, defaults: defaults, file: file, available: true) { owner, _ in
            engine.sync = owner
            return engine
        }
        sync.start()
        return sync
    }

    private func site(_ title: String) -> Bookmark {
        Bookmark.site(title, URL(string: "https://\(title.lowercased()).example/")!)
    }

    /// A Mac with no bookmarks sends no bookmarks: stamped as it joins,
    /// "none" would be the latest, and win over the bookmarks another Mac
    /// had and hadn't sent yet.
    func testAMacWithNoBookmarksWritesNoBookmarksRecord() async {
        let mac = FakeMac(), engine = FakeEngine()
        let sync = await joined(mac, engine)
        XCTAssertFalse(engine.saved.contains("bookmarks"), "no bookmarks is not where a Mac starts")
        XCTAssertNil(sync.outgoing("bookmarks"))

        engine.saved = []
        let theirs = [Bookmark.folder("Reading", [site("Docs")]), site("News")]
        sync.arrived("bookmarks", data: json(theirs), at: Date(timeIntervalSinceNow: -60), fields: nil)
        XCTAssertEqual(mac.marks, theirs)
        XCTAssertEqual(engine.saved, [])
    }

    /// Nor its spaces, while all it has is the first one as a new install
    /// makes it. That list, sent as the latest, tells every other Mac to
    /// delete its other spaces, tabs, pins and sign-ins with them.
    func testAMacWithOnlyTheFirstSpaceWritesNoSpacesRecord() async {
        let mac = FakeMac(), engine = FakeEngine()
        mac.pinList[first] = [pin("a", "https://a.example/")]
        let sync = await joined(mac, engine)
        XCTAssertTrue(engine.saved.contains(pinsKey(first)), "what it has goes up")
        XCTAssertFalse(engine.saved.contains("spaces"), "one untouched space is not a list of spaces")
        XCTAssertNil(sync.outgoing("spaces"))

        engine.saved = []
        let work = Space(id: UUID(), name: "Work", colour: 2)
        sync.arrived("spaces", data: json([Space.first(), work]), at: Date(timeIntervalSinceNow: -60), fields: nil)
        XCTAssertEqual(mac.spaceList.map(\.id), [first, work.id])
        XCTAssertEqual(engine.saved, [])
    }

    /// A first space the person named is theirs, and goes up.
    func testAFirstSpaceThePersonChangedGoesUp() async {
        let mac = FakeMac(), engine = FakeEngine()
        mac.spaceList[0].name = "Home"
        _ = await joined(mac, engine)
        XCTAssertTrue(engine.saved.contains("spaces"))
    }

    /// Nor the settings a new install has: they are nobody's choice.
    func testAMacWithANewInstallsSettingsWritesNoSettingsRecord() async {
        let mac = FakeMac(), engine = FakeEngine()
        let untouched = SharedSettings(engine: Engine.standard.rawValue, custom: "", suggest: "", look: Look.system.rawValue)
        mac.shared = untouched
        let sync = await joined(mac, engine)
        XCTAssertFalse(engine.saved.contains("settings"))

        engine.saved = []
        let theirs = SharedSettings(engine: "kagi", custom: "", suggest: "", look: "dark")
        sync.arrived("settings", data: json(theirs), at: Date(timeIntervalSinceNow: -60), fields: nil)
        XCTAssertEqual(mac.shared, theirs)
        XCTAssertEqual(engine.saved, [])
        // Put back as they were while Lun runs: that is a choice, and goes up.
        mac.shared = untouched
        sync.publish()
        XCTAssertEqual(engine.saved, ["settings"])
    }

    /// An old Mac with everything and a new one with nothing, turned on a
    /// moment apart, the new one's records reaching iCloud first. Each a
    /// whole ICloudSync over one folder standing for iCloud.
    func testAMacThatStartsWithNothingClearsNothingOnAnotherMac() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("icloud-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        var suites: [String] = []
        defer { for suite in suites { UserDefaults.standard.removePersistentDomain(forName: suite) } }
        func device(_ mac: FakeMac) -> (sync: ICloudSync, engine: ICloudFolderEngine) {
            let suite = "icloud-tests-\(UUID().uuidString)"
            suites.append(suite)
            let engine = ICloudFolderEngine(folder: folder)
            let sync = ICloudSync(local: mac, defaults: UserDefaults(suiteName: suite)!, file: nil, available: true) { owner, _ in
                engine.owner = owner
                return engine
            }
            return (sync, engine)
        }
        let old = FakeMac(), new = FakeMac()
        let work = Space(id: UUID(), name: "Work", colour: 2), folderID = UUID()
        let spaces = [Space.first(), work]
        let marks = [Bookmark.folder("Reading", [site("Docs")]), site("News")]
        let folders = [PinFolder(id: folderID, name: "Daily")]
        let pins = [row("d", in: folderID)], workPins = [pin("w", "https://work.example/")]
        let settings = SharedSettings(engine: "kagi", custom: "", suggest: "", look: "dark")
        old.spaceList = spaces
        old.marks = marks
        old.folderList[first] = folders
        old.pinList[first] = pins
        old.pinList[work.id] = workPins
        old.shared = settings
        new.shared = SharedSettings(engine: Engine.standard.rawValue, custom: "", suggest: "", look: Look.system.rawValue)
        let a = device(old), b = device(new)

        a.sync.turnOn()
        await a.sync.join()
        b.sync.turnOn()
        await b.sync.join()
        b.engine.flush()
        a.engine.flush()
        for _ in 0..<3 {
            try await b.engine.fetch()
            b.engine.flush()
            try await a.engine.fetch()
            a.engine.flush()
        }
        for (mac, which) in [(old, "the Mac that had them"), (new, "the new Mac")] {
            XCTAssertEqual(mac.spaceList.map(\.id), spaces.map(\.id), which)
            XCTAssertEqual(mac.marks, marks, which)
            XCTAssertEqual(mac.pinFolders(first).map(\.id), [folderID], which)
            XCTAssertEqual(mac.pins(first), pins, which)
            XCTAssertEqual(mac.pins(work.id), workPins, which)
            XCTAssertEqual(mac.shared, settings, which)
        }
        XCTAssertFalse(old.removedSpaces, "no space, with its tabs and sign-ins, was deleted")
        a.sync.turnOff()
        b.sync.turnOff()
    }

    /// A relaunch that reads no bookmarks where the last list written or
    /// read has some: bookmarks.json didn't decode (it is set aside, and
    /// reads as none) or is gone. Nobody deleted them, so they come back
    /// from that list rather than go up as none over every other device's.
    func testBookmarksThatCouldNotBeReadComeBackAndNoneIsNotSent() async throws {
        let kept = [Bookmark.folder("Reading", [site("Docs")]), site("News")]
        let file = try keptLedger(["bookmarks": json(kept)])
        let mac = FakeMac(), engine = FakeEngine()
        // Added on another Mac while this one was quit.
        let newer = kept + [site("Later")]
        engine.cloud = [("bookmarks", json(newer), Date(timeIntervalSinceNow: -600))]
        let sync = launched(mac, engine, ledger: file)
        XCTAssertEqual(mac.marks, kept, "back before anything is sent")
        await until { engine.fetches > 0 && mac.marks.count == 3 }
        sync.publish()
        XCTAssertEqual(mac.marks, newer, "and what was added elsewhere meanwhile is taken")
        XCTAssertFalse(engine.saved.contains("bookmarks"))
        sync.turnOff()
    }

    /// The same for a space's pin folders (pin-folders.json).
    func testPinFoldersThatCouldNotBeReadComeBackAndNoneIsNotSent() async throws {
        let work = UUID()
        let pins = [row("w", in: work)]
        let file = try keptLedger([ICloudMerge.foldersKey(first): json([ICloudMerge.CloudFolder(id: work, name: "Work")]),
                                   pinsKey(first): json(pins)])
        let mac = FakeMac(), engine = FakeEngine()
        mac.pinList[first] = pins
        let sync = launched(mac, engine, ledger: file)
        XCTAssertEqual(names(mac), ["Work"], "back before a window draws its rows")
        await until { engine.fetches > 0 }
        sync.publish()
        XCTAssertEqual(folderOf(mac, "w"), "Work")
        XCTAssertFalse(engine.saved.contains(ICloudMerge.foldersKey(first)))
        sync.turnOff()
    }

    /// spaces.json that didn't read gives a Mac the first space alone. Its
    /// other spaces come back from the last list written or read, with
    /// their pins; and the other Mac, told nothing, deletes none of its own.
    func testSpacesThatCouldNotBeReadComeBackAndAreNotDeletedOnAnotherMac() async throws {
        let work = Space(id: UUID(), name: "Work", colour: 2), play = Space(id: UUID(), name: "Play", colour: 4)
        let all = [Space.first(), work, play]
        let workPins = [pin("w", "https://work.example/")]
        let file = try keptLedger(["spaces": json(all), pinsKey(work.id): json(workPins)])
        let mac = FakeMac(), engine = FakeEngine()
        let sync = launched(mac, engine, ledger: file)
        XCTAssertEqual(mac.spaceList.map(\.id), all.map(\.id), "back before anything is sent")
        XCTAssertEqual(mac.pins(work.id), workPins)
        await until { engine.fetches > 0 }
        sync.publish()
        XCTAssertFalse(engine.saved.contains("spaces"))

        // The other Mac has the same spaces, and takes whatever this one sent.
        let other = FakeMac(), otherEngine = FakeEngine()
        other.spaceList = all
        other.pinList[work.id] = workPins
        let suite = "\(self.suite!)-other"
        addTeardownBlock { UserDefaults().removePersistentDomain(forName: suite) }
        let theirs = make(other, otherEngine, defaults: UserDefaults(suiteName: suite))
        theirs.turnOn()
        otherEngine.cloud = [("spaces", json(all), Date(timeIntervalSinceNow: -3600)),
                             (pinsKey(work.id), json(workPins), Date(timeIntervalSinceNow: -3600))]
        await theirs.join()
        try await relay(sync, engine, to: otherEngine)
        XCTAssertEqual(other.spaceList.map(\.id), all.map(\.id), "Work and Play, their tabs and sign-ins, still there")
        XCTAssertFalse(other.removedSpaces)
        XCTAssertEqual(other.pins(work.id), workPins)
        sync.turnOff()
        theirs.turnOff()
    }

    /// spaces.json and pins.json back from an older copy (Backups): not
    /// empty, so nothing about them says they didn't read, and all that was
    /// added since would go up as deleted. It comes back instead.
    func testListsBackFromAnOlderCopyDeleteNothingAddedSince() async throws {
        let work = Space(id: UUID(), name: "Work", colour: 2), play = Space(id: UUID(), name: "Play", colour: 4)
        let old = pin("o", "https://old.example/"), new = pin("n", "https://new.example/")
        let folder = PinFolder(id: UUID(), name: "New")
        let agreed = ["spaces": json([Space.first(), work, play]), pinsKey(work.id): json([old, new]),
                      ICloudMerge.foldersKey(work.id): json([ICloudMerge.CloudFolder(id: folder.id, name: "New")])]
        let file = try keptLedger(agreed)
        let mac = FakeMac(), engine = FakeEngine()
        mac.spaceList = [Space.first(), work]
        mac.pinList[work.id] = [old]
        mac.behind = true
        let sync = launched(mac, engine, ledger: file)
        XCTAssertEqual(mac.spaceList.map(\.id), [first, work.id, play.id])
        XCTAssertEqual(mac.pins(work.id).map(\.id), [old.id, new.id])
        XCTAssertEqual(mac.pinFolders(work.id).map(\.id), [folder.id])
        await until { engine.fetches > 0 }
        sync.publish()
        XCTAssertEqual(engine.saved.filter { $0 == "spaces" || $0.hasPrefix("pins.") || $0.hasPrefix("pinfolders.") }, [])
        sync.turnOff()

        // The same lists read as they are: what they lack was deleted here.
        let chosen = FakeMac(), its = FakeEngine()
        chosen.spaceList = [Space.first(), work]
        chosen.pinList[work.id] = [old]
        chosen.folderList[work.id] = [folder]
        let other = launched(chosen, its, ledger: try keptLedger(agreed))
        XCTAssertEqual(chosen.spaceList.map(\.id), [first, work.id])
        await until { its.fetches > 0 }
        other.publish()
        XCTAssertTrue(its.saved.contains("spaces"))
        XCTAssertTrue(its.saved.contains(pinsKey(work.id)))
        other.turnOff()
    }

    /// The last bookmark deleted, the last other space closed and the last
    /// folder removed while Lun runs are the "nothing" that does go up.
    func testRemovingTheLastOneHereGoesUp() async throws {
        let mac = FakeMac(), engine = FakeEngine()
        let folderID = UUID()
        mac.spaceList = [Space.first(), Space(id: UUID(), name: "Work", colour: 2)]
        mac.marks = [site("News")]
        mac.folderList[first] = [PinFolder(id: folderID, name: "Daily")]
        mac.pinList[first] = [row("d", in: folderID)]
        let sync = await joined(mac, engine)
        engine.saved = []
        mac.spaceList = [Space.first()]
        mac.marks = []
        mac.folderList[first] = []
        sync.publish()
        XCTAssertEqual(Set(engine.saved), ["spaces", "bookmarks", ICloudMerge.foldersKey(first)])
        XCTAssertEqual(text(sync.outgoing("bookmarks")?.data), "[]")
        XCTAssertEqual(text(sync.outgoing(ICloudMerge.foldersKey(first))?.data), "[]")
        let sent = try XCTUnwrap(sync.outgoing("spaces").flatMap { ICloudMerge.decode([Space].self, $0.data) })
        XCTAssertEqual(sent, [Space.first()])
    }

    /// The last pin unpinned and the last bookmark deleted, then Lun quit
    /// inside the two seconds before they are offered. The quit stamps
    /// them and keeps them, and the next launch sends them: it doesn't
    /// read "none" as a store that didn't load, and bring them back.
    func testARemovalStillWaitingAtQuitIsKeptAndSentAtTheNextLaunch() async throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("icloud-\(UUID().uuidString).json")
        addTeardownBlock { try? FileManager.default.removeItem(at: file) }
        let mac = FakeMac()
        mac.pinList[first] = [pin("a", "https://a.example/")]
        mac.marks = [site("News")]
        do {
            let engine = FakeEngine()
            // Lun is gone before iCloud has taken anything.
            engine.accepts = false
            let sync = ICloudSync(local: mac, defaults: defaults, file: file, available: true) { owner, _ in
                engine.sync = owner
                return engine
            }
            sync.turnOn()
            await sync.join()
            mac.pinList[first] = []
            mac.marks = []
            // As the list that changed says so (Bookmarks.save).
            NotificationCenter.default.post(name: Bookmarks.saved, object: nil)
            sync.flush()
        }
        let kept = try JSONDecoder().decode(ICloudLedger.self, from: Data(contentsOf: file))
        XCTAssertEqual(text(kept.values[pinsKey(first)]), "[]")
        XCTAssertEqual(text(kept.values["bookmarks"]), "[]")
        XCTAssertEqual(kept.unsent?.isSuperset(of: [pinsKey(first), "bookmarks"]), true)

        let engine = FakeEngine()
        let sync = launched(mac, engine, ledger: file)
        XCTAssertEqual(mac.pins(first), [], "what was unpinned stays unpinned")
        XCTAssertEqual(mac.marks, [])
        XCTAssertTrue(engine.saved.contains(pinsKey(first)), "and goes up now")
        XCTAssertTrue(engine.saved.contains("bookmarks"))
        XCTAssertEqual(text(sync.outgoing("bookmarks")?.data), "[]")
        // Taken by iCloud: not handed over again at the launch after.
        sync.saved("bookmarks", fields: nil)
        XCTAssertEqual(sync.ledger.unsent?.contains("bookmarks"), false)
        sync.turnOff()
    }

    // MARK: - two Macs that both have something, joining at the same moment (issue 130)

    /// Another Mac's sync, with settings of its own.
    private func another(_ mac: FakeMac, _ engine: FakeEngine, _ name: String = "b") -> ICloudSync {
        let suite = "\(self.suite!)-\(name)"
        addTeardownBlock { UserDefaults().removePersistentDomain(forName: suite) }
        return make(mac, engine, defaults: UserDefaults(suiteName: suite))
    }

    private func unique(_ keys: [String]) -> [String] { Array(NSOrderedSet(array: keys)) as! [String] }
    private func letters(_ mac: FakeMac) -> [String] { mac.pins(first).map(\.letter) }

    /// Two Macs, each with pins, bookmarks, a space and a pin folder of
    /// its own, turned on at the same moment: each reads iCloud before the
    /// other's records are there, and sends its own. A's get there first;
    /// B's are refused for them, as CloudKit refuses a save over a version
    /// the sender hasn't read. B's stamps are the later ones, and latest
    /// wins would put B's lists over A's on both.
    func testTwoMacsJoiningAtTheSameMomentLoseNothing() async throws {
        let a = FakeMac(), ea = FakeEngine(), b = FakeMac(), eb = FakeEngine()
        ea.accepts = false
        eb.accepts = false
        // The same page pinned and bookmarked on both, under an id each.
        a.pinList[first] = [pin("a", "https://a.example/"), pin("m", "https://mail.example/")]
        b.pinList[first] = [pin("b", "https://b.example/"), pin("m", "https://mail.example/")]
        a.marks = [site("News"), Bookmark.folder("Reading", [site("Docs")])]
        b.marks = [site("Mine"), site("News")]
        let work = Space(id: UUID(), name: "Work", colour: 2), play = Space(id: UUID(), name: "Play", colour: 4)
        a.spaceList = [Space.first(), work]
        b.spaceList = [Space.first(), play]
        a.folderList[first] = [PinFolder(id: UUID(), name: "Daily")]
        b.folderList[first] = [PinFolder(id: UUID(), name: "Later")]
        let sa = make(a, ea), sb = another(b, eb)
        sa.turnOn()
        await sa.join()
        sb.turnOn()
        await sb.join()

        let fromA = unique(ea.saved), fromB = unique(eb.saved)
        ea.saved = []
        eb.saved = []
        for key in fromA { sa.saved(key, fields: nil) }
        for key in fromB {
            if fromA.contains(key), let theirs = sa.outgoing(key) {
                sb.conflict(key, serverData: theirs.data, serverAt: theirs.at, fields: nil)
            } else {
                sb.saved(key, fields: nil)
            }
        }
        // What B sends next reaches iCloud, and then A.
        try await relay(sb, eb, to: ea)

        for (mac, which) in [(a, "A"), (b, "B")] {
            XCTAssertEqual(mac.pins(first).map(\.home), ["https://a.example/", "https://mail.example/", "https://b.example/"], which)
            XCTAssertEqual(Bookmarks.urls(mac.marks).map(\.host), ["news.example", "docs.example", "mine.example"], which)
            XCTAssertEqual(mac.spaceList.map(\.name), ["Personal", "Work", "Play"], which)
            XCTAssertEqual(mac.pinFolders(first).map(\.name), ["Daily", "Later"], which)
        }
        XCTAssertEqual(a.pins(first), b.pins(first), "one list on both, ids and all")
        XCTAssertEqual(a.marks, b.marks)
    }

    /// The other Mac's list can also come by itself (a push, the next
    /// fetch) before iCloud has answered for this Mac's own, older than
    /// it: merged, not answered with ours. Once ours is taken the join is
    /// over, and what a later list lacks was unpinned there.
    func testAListThatComesBeforeOursIsTakenIsMergedThenLatestWins() async {
        let b = FakeMac(), eb = FakeEngine()
        eb.accepts = false
        b.pinList[first] = [pin("b", "https://b.example/")]
        let sync = await joined(b, eb)
        eb.saved = []
        let theirs = [pin("a", "https://a.example/")]
        sync.arrived(pinsKey(first), data: json(theirs), at: Date(timeIntervalSinceNow: -5), fields: nil)
        XCTAssertEqual(letters(b), ["a", "b"])
        XCTAssertEqual(eb.saved, [pinsKey(first)], "the two together go up")
        XCTAssertEqual(sync.outgoing(pinsKey(first)).flatMap { ICloudMerge.decode([PinDef].self, $0.data) }?.map(\.letter), ["a", "b"])

        sync.saved(pinsKey(first), fields: nil)
        sync.arrived(pinsKey(first), data: json(theirs), at: Date(timeIntervalSinceNow: 5), fields: nil)
        XCTAssertEqual(letters(b), ["a"], "unpinned on the other Mac after that: unpinned here")
    }

    /// A Mac that joined with no pins sent none. Its first pin, made
    /// before it has read the other Mac's list, is a first write as well.
    func testAFirstPinMadeBeforeTheOtherMacsListWasReadIsAddedToIt() async {
        let b = FakeMac(), eb = FakeEngine()
        eb.accepts = false
        let sync = await joined(b, eb)
        b.pinList[first] = [pin("b", "https://b.example/")]
        sync.publish()
        eb.saved = []
        let theirs = [pin("a", "https://a.example/"), pin("c", "https://c.example/")]
        sync.conflict(pinsKey(first), serverData: json(theirs), serverAt: Date(timeIntervalSinceNow: -60), fields: nil)
        XCTAssertEqual(letters(b), ["a", "c", "b"])
        XCTAssertEqual(eb.saved, [pinsKey(first)])
    }

    /// A third Mac at that moment: its list, merged with the first Mac's,
    /// is refused again for the second Mac's merge, which got there
    /// first. Still not taken, so merged again.
    func testAThirdMacJoiningAtThatMomentLosesNothingEither() async {
        let c = FakeMac(), ec = FakeEngine()
        ec.accepts = false
        c.pinList[first] = [pin("c", "https://c.example/")]
        let sync = await joined(c, ec)
        let a = pin("a", "https://a.example/"), b = pin("b", "https://b.example/")
        sync.conflict(pinsKey(first), serverData: json([a]), serverAt: Date(timeIntervalSinceNow: -10), fields: nil)
        XCTAssertEqual(letters(c), ["a", "c"])
        sync.conflict(pinsKey(first), serverData: json([a, b]), serverAt: Date(timeIntervalSinceNow: -5), fields: nil)
        XCTAssertEqual(letters(c), ["a", "b", "c"])
        XCTAssertEqual(sync.outgoing(pinsKey(first)).flatMap { ICloudMerge.decode([PinDef].self, $0.data) }?.map(\.letter), ["a", "b", "c"])
    }

    /// A first write with nothing in it iCloud's list doesn't have is not
    /// sent again, and the join is over for that record: a pin unpinned
    /// on the other Mac after that doesn't come back from here.
    func testAFirstWriteThatAddsNothingIsNotSentAndLatestWinsAfter() async {
        let b = FakeMac(), eb = FakeEngine()
        eb.accepts = false
        let p = pin("p", "https://p.example/"), q = pin("q", "https://q.example/")
        b.pinList[first] = [p]
        let sync = await joined(b, eb)
        eb.saved = []
        sync.conflict(pinsKey(first), serverData: json([p, q]), serverAt: Date(timeIntervalSinceNow: -5), fields: nil)
        XCTAssertEqual(letters(b), ["p", "q"])
        XCTAssertEqual(eb.saved, [], "iCloud's list has all of ours")
        sync.arrived(pinsKey(first), data: json([q]), at: Date(timeIntervalSinceNow: 5), fields: nil)
        XCTAssertEqual(letters(b), ["q"])
    }

    /// The same moment, as two whole ICloudSyncs over one folder standing
    /// for iCloud, which refuses a record written over one its sender
    /// hasn't read: whichever Mac's records get there first.
    func testTwoMacsWithDataJoiningOverTheStandInLoseNothing() async throws {
        var suites: [String] = []
        defer { for suite in suites { UserDefaults.standard.removePersistentDomain(forName: suite) } }
        for bFirst in [false, true] {
            let folder = FileManager.default.temporaryDirectory.appendingPathComponent("icloud-\(UUID().uuidString)")
            defer { try? FileManager.default.removeItem(at: folder) }
            func device(_ mac: FakeMac) -> (sync: ICloudSync, engine: ICloudFolderEngine) {
                let suite = "icloud-tests-\(UUID().uuidString)"
                suites.append(suite)
                let engine = ICloudFolderEngine(folder: folder)
                let sync = ICloudSync(local: mac, defaults: UserDefaults(suiteName: suite)!, file: nil, available: true) { owner, _ in
                    engine.owner = owner
                    return engine
                }
                return (sync, engine)
            }
            let one = FakeMac(), two = FakeMac()
            let work = Space(id: UUID(), name: "Work", colour: 2), play = Space(id: UUID(), name: "Play", colour: 4)
            one.spaceList = [Space.first(), work]
            two.spaceList = [Space.first(), play]
            one.pinList[first] = [pin("a", "https://a.example/")]
            two.pinList[first] = [pin("b", "https://b.example/")]
            one.pinList[work.id] = [pin("w", "https://work.example/")]
            two.pinList[play.id] = [pin("p", "https://play.example/")]
            one.marks = [site("News")]
            two.marks = [site("Mine")]
            let a = device(one), b = device(two)
            a.sync.turnOn()
            await a.sync.join()
            b.sync.turnOn()
            await b.sync.join()
            if bFirst { b.engine.flush(); a.engine.flush() } else { a.engine.flush(); b.engine.flush() }
            for _ in 0..<3 {
                try await b.engine.fetch()
                b.engine.flush()
                try await a.engine.fetch()
                a.engine.flush()
            }
            for (mac, which) in [(one, "the first Mac"), (two, "the second Mac")] {
                let order = "\(which), \(bFirst ? "second" : "first") Mac's records there first"
                XCTAssertEqual(Set(letters(mac)), ["a", "b"], order)
                XCTAssertEqual(Set(mac.spaceList.map(\.name)), ["Personal", "Work", "Play"], order)
                XCTAssertEqual(mac.pins(work.id).map(\.letter), ["w"], order)
                XCTAssertEqual(mac.pins(play.id).map(\.letter), ["p"], order)
                XCTAssertEqual(Set(mac.marks.map(\.title)), ["News", "Mine"], order)
            }
            XCTAssertEqual(one.pins(first), two.pins(first), "one list on both")
            XCTAssertEqual(one.spaceList.map(\.id), two.spaceList.map(\.id))
            a.sync.turnOff()
            b.sync.turnOff()
        }
    }

    // MARK: - spaces merge space by space (#520)

    func testSpacesMergeSpaceBySpace() {
        let work = Space(id: UUID(), name: "Work", colour: 1), play = Space(id: UUID(), name: "Play", colour: 2)
        let base = [Space.first(), work, play]
        var red = work
        red.colour = 5
        let mine = Space(id: UUID(), name: "Mine", colour: 3), theirs = Space(id: UUID(), name: "Theirs", colour: 4)
        // Each side made one, ours recoloured Work, theirs deleted Play:
        // all of it is kept, whichever list is newer.
        for newer in [true, false] {
            let met = ICloudMerge.merge(spaces: [Space.first(), work, theirs], ours: [Space.first(), red, play, mine],
                                        base: base, theirsNewer: newer)
            XCTAssertEqual(met.map(\.name), ["Personal", "Work", "Mine", "Theirs"], "newer: \(newer)")
            XCTAssertEqual(met.first { $0.id == work.id }?.colour, 5, "our change kept over their unchanged copy")
        }
        // Changed on both sides: the newer list's.
        var blue = work
        blue.colour = 7
        XCTAssertEqual(ICloudMerge.merge(spaces: [blue], ours: [red], base: [work], theirsNewer: true).first?.colour, 7)
        XCTAssertEqual(ICloudMerge.merge(spaces: [blue], ours: [red], base: [work], theirsNewer: false).first?.colour, 5)
        // Deleted here: it stays deleted though their list still has it.
        XCTAssertEqual(ICloudMerge.merge(spaces: [work, play], ours: [work], base: [work, play], theirsNewer: true).map(\.id),
                       [work.id])
        // Moved here, not there: our order.
        XCTAssertEqual(ICloudMerge.merge(spaces: [work, play], ours: [play, work], base: [work, play], theirsNewer: true).map(\.id),
                       [play.id, work.id])
        // No list known: nothing taken for deleted.
        XCTAssertEqual(Set(ICloudMerge.merge(spaces: [work], ours: [play], base: nil, theirsNewer: true).map(\.id)),
                       [work.id, play.id])
    }

    /// The report: two Macs on, a space made on one while the other changes
    /// a colour without having read it. The second Mac's list, newer, was
    /// written whole over the first's, and the new space vanished on both;
    /// the colour went back the same way the other time round.
    func testASpaceMadeOnOneMacSurvivesAColourChangedOnTheOther() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("icloud-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        var suites: [String] = []
        defer { for suite in suites { UserDefaults.standard.removePersistentDomain(forName: suite) } }
        func device(_ mac: FakeMac) -> (sync: ICloudSync, engine: ICloudFolderEngine) {
            let suite = "icloud-tests-\(UUID().uuidString)"
            suites.append(suite)
            let engine = ICloudFolderEngine(folder: folder)
            let sync = ICloudSync(local: mac, defaults: UserDefaults(suiteName: suite)!, file: nil, available: true) { owner, _ in
                engine.owner = owner
                return engine
            }
            return (sync, engine)
        }
        let home = FakeMac(), office = FakeMac()
        let work = Space(id: UUID(), name: "Work", colour: 1)
        home.spaceList = [Space.first(), work]
        let a = device(home), b = device(office)
        a.sync.turnOn()
        await a.sync.join()
        a.engine.flush()
        b.sync.turnOn()
        await b.sync.join()
        b.engine.flush()
        try await a.engine.fetch()
        a.engine.flush()
        XCTAssertEqual(office.spaceList.map(\.id), [first, work.id])

        // The office Mac makes a space; the home Mac, not having read it,
        // recolours Work a moment later.
        let made = Space(id: UUID(), name: "Dashlane", colour: 3)
        office.spaceList.append(made)
        b.sync.publish()
        b.engine.flush()
        home.spaceList[1].colour = 6
        a.sync.publish()
        a.engine.flush()
        for _ in 0..<2 {
            try await b.engine.fetch()
            b.engine.flush()
            try await a.engine.fetch()
            a.engine.flush()
        }
        for (mac, which) in [(home, "home"), (office, "office")] {
            XCTAssertEqual(mac.spaceList.map(\.id), [first, work.id, made.id], which)
            XCTAssertEqual(mac.spaceList.first { $0.id == work.id }?.colour, 6, which)
        }
        a.sync.turnOff()
        b.sync.turnOff()
    }

    /// A list stamped before this Mac's own (the other Mac's clock behind,
    /// or this Mac's list written a moment later) was ignored, and this
    /// Mac's went up over it: the space made there, and the colour changed
    /// there, were lost on both.
    func testAnOlderListStillBringsItsNewSpaceAndColour() async {
        let mac = FakeMac(), engine = FakeEngine()
        let work = Space(id: UUID(), name: "Work", colour: 1)
        mac.spaceList = [Space.first(), work]
        let sync = await joined(mac, engine)
        engine.saved = []
        var red = work
        red.colour = 5
        let made = Space(id: UUID(), name: "Dashlane", colour: 3)
        sync.arrived("spaces", data: json([Space.first(), red, made]), at: Date(timeIntervalSinceNow: -60), fields: nil)
        XCTAssertEqual(mac.spaceList.map(\.id), [first, work.id, made.id])
        XCTAssertEqual(mac.spaceList.first { $0.id == work.id }?.colour, 5)
        XCTAssertEqual(engine.saved, [], "theirs is the merged list: nothing of ours to add")

        // Deleted there a moment later, its stamp still behind ours: gone.
        sync.arrived("spaces", data: json([Space.first(), red]), at: Date(timeIntervalSinceNow: -30), fields: nil)
        XCTAssertEqual(mac.spaceList.map(\.id), [first, work.id])
    }

    /// A ledger kept by 0.1.12 has no spacesBase. The last list it read
    /// stands in: a space deleted on the other Mac is deleted here, not
    /// taken for one only this Mac has and sent back.
    func testALedgerFromBeforeTheMergeStillCarriesADeletion() async throws {
        let work = Space(id: UUID(), name: "Work", colour: 1), play = Space(id: UUID(), name: "Play", colour: 2)
        let list = [Space.first(), work, play]
        var old = ICloudLedger()
        old.joined = true
        old.folders = true
        old.values["spaces"] = ICloudMerge.outgoing(list.map(ICloudMerge.forCloud), over: nil, shape: .spaces)
        old.at["spaces"] = Date(timeIntervalSinceNow: -60)
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("icloud-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: file) }
        let written = try JSONEncoder().encode(old)
        XCTAssertFalse(text(written).contains("spacesBase"), "as 0.1.12 wrote it")
        try written.write(to: file)

        let mac = FakeMac(), engine = FakeEngine()
        mac.spaceList = list
        defaults.set(true, forKey: ICloudSync.onKey)
        let sync = ICloudSync(local: mac, defaults: defaults, file: file, available: true) { owner, _ in
            engine.sync = owner
            return engine
        }
        sync.start()
        await until { engine.fetches > 0 }
        XCTAssertTrue(sync.joined)
        engine.saved = []
        sync.arrived("spaces", data: json([Space.first(), work]), at: Date(timeIntervalSinceNow: 5), fields: nil)
        XCTAssertEqual(mac.spaceList.map(\.id), [first, work.id], "deleted on the other Mac: deleted here")
        XCTAssertFalse(engine.saved.contains("spaces"), "and not sent back")
        sync.turnOff()
    }

    // MARK: - on and off

    func testOffByDefaultAndNothingRuns() {
        let mac = FakeMac(), engine = FakeEngine()
        let sync = make(mac, engine)
        XCTAssertFalse(sync.on)
        XCTAssertFalse(sync.isScheduled)
        sync.start()
        sync.publish()
        sync.refresh()
        XCTAssertFalse(sync.isScheduled)
        XCTAssertNil(engine.sync?.engine, "no engine made")
        XCTAssertEqual(engine.fetches, 0)
        XCTAssertEqual(engine.saved, [])
        XCTAssertNil(defaults.object(forKey: ICloudSync.onKey))
    }

    func testABuildWithoutICloudCantTurnItOn() {
        let sync = make(FakeMac(), FakeEngine(), available: false)
        sync.turnOn()
        XCTAssertFalse(sync.on)
        XCTAssertFalse(sync.isScheduled)
        XCTAssertEqual(sync.summary(folderSyncOn: false, otherwise: "x"), "Needs a build of Lun signed for iCloud")
    }

    func testTurningOffTakesOnlyThisMacsTabsAway() async {
        let mac = FakeMac(), engine = FakeEngine()
        mac.tabs = [DeviceTabs.Page(url: "https://a.example/", title: "A")]
        let sync = await joined(mac, engine)
        let key = sync.ledger.deviceKey
        sync.turnOff()
        XCTAssertEqual(engine.deleted, [key])
        XCTAssertFalse(sync.on)
        XCTAssertFalse(sync.isScheduled)
        XCTAssertNil(defaults.object(forKey: ICloudSync.onKey))
        XCTAssertEqual(sync.ledger.deviceKey, key, "the same device when it comes back")
    }

    func testADeletedZoneTurnsSyncOffAndSaysWhy() async {
        let mac = FakeMac(), engine = FakeEngine()
        mac.tabs = [DeviceTabs.Page(url: "https://a.example/", title: "A")]
        engine.cloud = [("device.PHONE", json(DeviceTabs(name: "iPhone", platform: "ios", at: Date(),
                                                         tabs: [DeviceTabs.Page(url: "https://b.example/", title: "B")])), Date())]
        let sync = await joined(mac, engine)
        mac.pinList[first] = [pin("p", "https://p.example/")]
        engine.saved = []
        sync.zoneGone()
        XCTAssertFalse(sync.on)
        XCTAssertFalse(sync.isScheduled)
        XCTAssertNil(defaults.object(forKey: ICloudSync.onKey))
        XCTAssertTrue(sync.others.isEmpty, "the other devices' tabs go with it")
        XCTAssertFalse(sync.joined)
        XCTAssertEqual(sync.summary(folderSyncOn: false, otherwise: "x"), ICloudSync.deletedElsewhere)
        // Nothing goes back up, now or later.
        sync.publish()
        XCTAssertEqual(engine.saved, [])
        XCTAssertEqual(engine.deleted, [])
        XCTAssertEqual(mac.pins(first).count, 1, "what is on this Mac stays")
        // Turned on again: a device joining, and the line is its own again.
        sync.turnOn()
        XCTAssertTrue(sync.on)
        XCTAssertNil(sync.offReason)
    }

    /// Until `condition`, or two seconds.
    private func until(_ condition: () -> Bool) async {
        for _ in 0..<200 where !condition() { try? await Task.sleep(nanoseconds: 10_000_000) }
    }

    /// CloudKit's crash on a real account ("Cannot await a call into
    /// CKSyncEngine from within a delegate callback"): every path that can
    /// start from a callback, or from a button, timer or menu while one
    /// runs, awaits the engine only from a detached task.
    func testNothingAwaitsTheEngineFromInsideACallback() async {
        let mac = FakeMac(), engine = FakeEngine()
        let sync = make(mac, engine)

        // Turned on: the first fetch.
        Callback.$inside.withValue(true) { sync.turnOn() }
        await until { sync.joined }
        XCTAssertTrue(sync.joined)

        // Signed out and in again, as CKSyncEngine says it: a join, so a fetch.
        let before = engine.fetches
        Callback.$inside.withValue(true) {
            sync.accountChanged(.signedOut)
            sync.accountChanged(.signedIn)
        }
        await until { sync.joined && engine.fetches > before }
        XCTAssertTrue(sync.joined, "joined again after signing in")

        // Back in front, the timer: a fetch.
        let again = engine.fetches
        Callback.$inside.withValue(true) { sync.refresh() }
        await until { engine.fetches > again }
        XCTAssertGreaterThan(engine.fetches, again)

        // Turned off: this Mac's tabs deleted and sent.
        Callback.$inside.withValue(true) { sync.turnOff() }
        await until { engine.sends > 0 }
        XCTAssertEqual(engine.sends, 1)

        // On again, then Delete Search's data from iCloud.
        Callback.$inside.withValue(true) { sync.turnOn() }
        await until { sync.joined }
        Callback.$inside.withValue(true) { sync.erase() }
        await until { engine.erased }
        XCTAssertTrue(engine.erased)

        // On again, then the zone deleted elsewhere: off, nothing awaited.
        Callback.$inside.withValue(true) { sync.turnOn() }
        await until { sync.joined }
        Callback.$inside.withValue(true) { sync.zoneGone() }
        XCTAssertFalse(sync.on)

        XCTAssertEqual(engine.awaitedInside, [], "awaited from inside a callback: CloudKit would stop the app")
    }

    func testSigningOutForgetsTheLastAccount() async {
        let mac = FakeMac(), engine = FakeEngine()
        engine.cloud = [("device.PHONE", json(DeviceTabs(name: "iPhone", platform: "ios", at: Date(),
                                                         tabs: [DeviceTabs.Page(url: "https://a.example/", title: "A")])), Date())]
        let sync = await joined(mac, engine)
        XCTAssertFalse(sync.others.isEmpty)
        sync.accountChanged(.signedOut)
        XCTAssertTrue(sync.others.isEmpty)
        XCTAssertFalse(sync.joined)
        XCTAssertTrue(sync.ledger.values.isEmpty)
    }

    // MARK: - pin folders, between two Macs (idea 903)

    /// What one Mac sent, handed to the other as iCloud would on its next
    /// fetch: `only`, the records whose names start so, the rest held back.
    private func relay(_ from: ICloudSync, _ sent: FakeEngine, to engine: FakeEngine, only: String? = nil,
                       at: Date = Date()) async throws {
        let keys = Array(NSOrderedSet(array: sent.saved)) as! [String]
        var held: [String] = []
        for key in keys {
            if let only, !key.hasPrefix(only) { held.append(key); continue }
            guard let out = from.outgoing(key) else { continue }
            engine.cloud.append((key, out.data, max(out.at, at)))
        }
        sent.saved = held
        try await engine.fetch()
    }

    private func row(_ letter: String, in folder: UUID?) -> PinDef {
        var def = pin(letter, "https://\(letter).example/")
        def.listed = true
        def.folder = folder
        return def
    }

    private func names(_ mac: FakeMac) -> [String] { mac.pinFolders(first).map(\.name) }
    private func folderOf(_ mac: FakeMac, _ letter: String) -> String? {
        guard let id = mac.pins(first).first(where: { $0.letter == letter })?.folder else { return nil }
        return mac.pinFolders(first).first { $0.id == id }?.name ?? "unknown"
    }

    /// Two Macs on the same iCloud, both joined, A's folder Work holding pin
    /// w and a loose pin l.
    private func twoMacs() async throws -> (a: FakeMac, ea: FakeEngine, sa: ICloudSync, b: FakeMac, eb: FakeEngine, sb: ICloudSync, work: UUID) {
        let a = FakeMac(), ea = FakeEngine(), b = FakeMac(), eb = FakeEngine()
        let work = UUID()
        a.folderList[first] = [PinFolder(id: work, name: "Work")]
        a.pinList[first] = [row("w", in: work), row("l", in: nil)]
        let sa = await joined(a, ea)
        // The other Mac's own settings.
        let other = "\(suite!)-b"
        addTeardownBlock { UserDefaults().removePersistentDomain(forName: other) }
        let sb = make(b, eb, defaults: UserDefaults(suiteName: other))
        sb.turnOn()
        for key in Array(NSOrderedSet(array: ea.saved)) as! [String] {
            if let out = sa.outgoing(key) { eb.cloud.append((key, out.data, out.at)) }
        }
        ea.saved = []
        await sb.join()
        XCTAssertTrue(sb.joined)
        eb.saved = []
        return (a, ea, sa, b, eb, sb, work)
    }

    func testAFolderOfPinsMadeOnOneMacIsAFolderOnTheOther() async throws {
        let m = try await twoMacs()
        XCTAssertEqual(names(m.b), ["Work"], "the folder came")
        XCTAssertEqual(m.b.pinFolders(first).first?.id, m.work)
        XCTAssertEqual(folderOf(m.b, "w"), "Work", "its pin is in it")
        XCTAssertNil(folderOf(m.b, "l"), "the loose pin is loose")
        // The record: what the folder is, never how a Mac shows it.
        let sent = try XCTUnwrap(object(m.sa.outgoing(ICloudMerge.foldersKey(first))?.data) as? [[String: Any]])
        XCTAssertEqual(Set(sent[0].keys), ["id", "name"])
    }

    func testRenamedNestedAndDeletedFoldersFollow() async throws {
        let m = try await twoMacs()
        // Renamed on A.
        m.a.folderList[first]![0].name = "Office"
        m.sa.publish()
        XCTAssertEqual(m.ea.saved, [ICloudMerge.foldersKey(first)], "a rename is the folders record alone")
        try await relay(m.sa, m.ea, to: m.eb)
        XCTAssertEqual(names(m.b), ["Office"])
        // A folder made inside it, a pin moved into that, on A.
        let inner = UUID()
        m.a.folderList[first]!.append(PinFolder(id: inner, name: "Docs", parent: m.work))
        m.a.pinList[first]![1].folder = inner
        m.sa.publish()
        try await relay(m.sa, m.ea, to: m.eb)
        XCTAssertEqual(m.b.pinFolders(first).first { $0.id == inner }?.parent, m.work, "nested as on A")
        XCTAssertEqual(folderOf(m.b, "l"), "Docs", "a pin moved into a folder")
        // Docs taken out to the top.
        m.a.folderList[first]![1].parent = nil
        m.sa.publish()
        try await relay(m.sa, m.ea, to: m.eb)
        XCTAssertNil(m.b.pinFolders(first).first { $0.id == inner }?.parent)
        // A pin moved out of its folder.
        m.a.pinList[first]![0].folder = nil
        m.sa.publish()
        try await relay(m.sa, m.ea, to: m.eb)
        XCTAssertNil(folderOf(m.b, "w"), "a pin moved out of a folder")
        // Docs deleted on A: what it held goes up to the top, as Delete Folder does.
        let gone = PinTree.removing(inner, folders: m.a.folderList[first]!, pins: m.a.pinList[first]!)
        m.a.folderList[first] = gone.folders
        m.a.pinList[first] = gone.pins
        m.sa.publish()
        try await relay(m.sa, m.ea, to: m.eb)
        XCTAssertEqual(names(m.b), ["Office"])
        XCTAssertEqual(m.b.pins(first).count, 2, "no pin lost")
        XCTAssertNil(folderOf(m.b, "l"))
        // The last folder deleted: the record says none.
        m.a.folderList[first] = []
        m.sa.publish()
        try await relay(m.sa, m.ea, to: m.eb)
        XCTAssertEqual(names(m.b), [])
        // And B's own change goes the other way.
        m.b.folderList[first] = [PinFolder(id: UUID(), name: "From B")]
        m.sb.publish()
        try await relay(m.sb, m.eb, to: m.ea)
        XCTAssertEqual(names(m.a), ["From B"])
    }

    func testPinsThatComeBeforeTheirFolderWaitForIt() async throws {
        let m = try await twoMacs()
        let later = UUID()
        m.a.folderList[first]!.append(PinFolder(id: later, name: "Later"))
        m.a.pinList[first]!.append(row("x", in: later))
        m.sa.publish()
        // The pins first, the folder held back.
        try await relay(m.sa, m.ea, to: m.eb, only: "pins.")
        XCTAssertEqual(m.b.pins(first).map(\.letter), ["w", "l", "x"], "the pin is here, not lost")
        XCTAssertEqual(m.b.pins(first).last?.folder, later, "and keeps its folder's id")
        XCTAssertEqual(folderOf(m.b, "x"), "unknown", "a folder not here yet: drawn at the top")
        // B writes its pins meanwhile: the folder's id goes with them.
        m.b.pinList[first]![0].name = "Renamed on B"
        m.sb.publish()
        let up = try XCTUnwrap(object(m.sb.outgoing("pins.\(first.uuidString)")?.data) as? [[String: Any]])
        XCTAssertEqual(up.last?["folder"] as? String, later.uuidString, "never stripped for a folder B doesn't have")
        XCTAssertFalse(m.eb.saved.contains(ICloudMerge.foldersKey(first)), "B doesn't write A's folders over")
        // The folder comes: the pin is in it.
        try await relay(m.sa, m.ea, to: m.eb)
        XCTAssertEqual(folderOf(m.b, "x"), "Later")
        XCTAssertEqual(names(m.b), ["Work", "Later"])
    }

    func testFoldingStaysOnEachMac() async throws {
        let m = try await twoMacs()
        m.a.folderList[first]![0].collapsed = true
        m.sa.publish()
        XCTAssertEqual(m.ea.saved, [], "folding a folder sends nothing")
        m.b.folderList[first]![0].collapsed = true
        m.a.folderList[first]![0].name = "Renamed"
        m.sa.publish()
        try await relay(m.sa, m.ea, to: m.eb)
        XCTAssertEqual(m.b.pinFolders(first).first?.name, "Renamed")
        XCTAssertEqual(m.b.pinFolders(first).first?.collapsed, true, "B's fold kept through A's rename")
    }

    func testAMacJoiningWithFoldersOfItsOwnKeepsThem() async throws {
        let mac = FakeMac(), engine = FakeEngine()
        let mine = UUID(), theirs = UUID()
        mac.folderList[first] = [PinFolder(id: mine, name: "Mine")]
        mac.pinList[first] = [row("m", in: mine)]
        engine.cloud = [(ICloudMerge.foldersKey(first), json([ICloudMerge.CloudFolder(id: theirs, name: "Theirs")]), Date()),
                        ("pins.\(first.uuidString)", json([row("t", in: theirs)]), Date())]
        let sync = await joined(mac, engine)
        XCTAssertEqual(names(mac), ["Theirs", "Mine"])
        XCTAssertEqual(folderOf(mac, "t"), "Theirs")
        XCTAssertEqual(folderOf(mac, "m"), "Mine")
        XCTAssertTrue(engine.saved.contains(ICloudMerge.foldersKey(first)), "the union goes up")
        _ = sync
    }

    func testASpaceWithNoFoldersWritesNoFolderRecord() async {
        let mac = FakeMac(), engine = FakeEngine()
        mac.pinList[first] = [pin("a", "https://a.example/")]
        let sync = await joined(mac, engine)
        XCTAssertFalse(engine.saved.contains(ICloudMerge.foldersKey(first)))
        XCTAssertNil(sync.outgoing(ICloudMerge.foldersKey(first)))
    }

    /// A Mac still on 1.0.16 kept the pinfolders record it couldn't read
    /// (canonical: "kept, never applied"). Updated, it merges it in on its
    /// first launch, before anything goes up: neither its own folders nor
    /// the other Mac's are written over.
    func testAMacUpdatedFrom1016TakesTheFoldersItSetAside() async throws {
        let theirs = UUID(), mine = UUID()
        var old = ICloudLedger()
        old.joined = true
        old.folders = nil
        let record = json([ICloudMerge.CloudFolder(id: theirs, name: "From A")])
        old.values[ICloudMerge.foldersKey(first)] = ICloudMerge.canonical(record)
        old.at[ICloudMerge.foldersKey(first)] = Date(timeIntervalSinceNow: -60)
        // As 1.0.16 wrote it: no "folders" key at all.
        var written = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(old)) as? [String: Any])
        XCTAssertNil(written["folders"])
        written["folders"] = nil
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("icloud-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: file) }
        try JSONSerialization.data(withJSONObject: written).write(to: file)

        let mac = FakeMac(), engine = FakeEngine()
        mac.folderList[first] = [PinFolder(id: mine, name: "Mine")]
        defaults.set(true, forKey: ICloudSync.onKey)
        let sync = ICloudSync(local: mac, defaults: defaults, file: file, available: true) { owner, _ in
            engine.sync = owner
            return engine
        }
        sync.start()
        await until { sync.ledger.folders == true }
        XCTAssertTrue(sync.joined, "an old ledger still reads")
        XCTAssertEqual(names(mac), ["From A", "Mine"])
        await until { engine.saved.contains(ICloudMerge.foldersKey(first)) }
        let up = try XCTUnwrap(object(sync.outgoing(ICloudMerge.foldersKey(first))?.data) as? [[String: Any]])
        XCTAssertEqual(up.compactMap { $0["name"] as? String }, ["From A", "Mine"])
        sync.turnOff()
    }

    /// A Lun from before a pinned split could have a name kept the one
    /// another Mac gave it, in the record alone. Updated, it takes it from
    /// there before its own pins, which have none, go up over it. Once: a
    /// name taken away here after that is gone.
    func testAMacUpdatedTakesTheSplitNameItKeptWithoutKnowingIt() async throws {
        let key = "pins.\(first.uuidString)", pair = UUID()
        var a = pin("a", "https://a.example/"), b = pin("b", "https://b.example/")
        (a.pair, b.pair) = (pair, pair)
        let mine = [a, b, pin("c", "https://c.example/")]
        var record = mine
        for at in 0..<2 { (record[at].pairName, record[at].stacked) = ("Invoices", true) }
        // Left on a pin that is in no split here.
        (record[2].pairName, record[2].stacked) = ("Stale", true)
        var old = ICloudLedger(folders: true)
        old.joined = true
        old.values[key] = ICloudMerge.canonical(json(record))
        old.at[key] = Date(timeIntervalSinceNow: -60)
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("icloud-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: file) }
        try JSONEncoder().encode(old).write(to: file)

        let mac = FakeMac(), engine = FakeEngine()
        mac.pinList[first] = mine
        defaults.set(true, forKey: ICloudSync.onKey)
        let sync = ICloudSync(local: mac, defaults: defaults, file: file, available: true) { owner, _ in
            engine.sync = owner
            return engine
        }
        sync.start()
        await until { sync.ledger.pairNames == true }
        XCTAssertEqual(mac.pins(first).map(\.pairName), ["Invoices", "Invoices", nil])
        XCTAssertEqual(mac.pins(first).map(\.stacked), [true, true, nil], "and the way it lies there")
        for at in 0..<2 { (mac.pinList[first]![at].pairName, mac.pinList[first]![at].stacked) = (nil, nil) }
        sync.publish()
        XCTAssertFalse(text(sync.outgoing(key)?.data).contains("Invoices"), "taken away here, and there")
        XCTAssertFalse(text(sync.outgoing(key)?.data).contains("stacked"), "turned back here, and there")
        sync.turnOff()
    }

    /// What a Mac on 1.0.16 does with the new record, as its code reads it:
    /// a record name it doesn't know is kept as it came, never applied,
    /// never written; its pins, folder ids and all, read as before.
    func testARecordNameABuildDoesntKnowIsKeptAndLeftAlone() async throws {
        let mac = FakeMac(), engine = FakeEngine()
        let sync = await joined(mac, engine)
        engine.saved = []
        let data = Data(#"[{"id":"\#(UUID().uuidString)","name":"X"}]"#.utf8)
        sync.arrived("somethingnew.\(first.uuidString)", data: data, at: Date(), fields: nil)
        XCTAssertEqual(sync.ledger.values["somethingnew.\(first.uuidString)"], data)
        XCTAssertEqual(mac.adopted, [])
        sync.publish()
        XCTAssertEqual(engine.saved, [])
        // And a pins record whose folder ids point nowhere reads whole.
        let defs = try JSONDecoder().decode([PinDef].self, from: json([row("a", in: UUID())]))
        XCTAssertNotNil(defs.first?.folder)
    }

    // MARK: - a Mac set up from another (Migration Assistant)

    func testALedgerFromAnotherMacStartsAgainAsANewDevice() {
        var kept = ICloudLedger(mac: "aaaa")
        kept.joined = true
        kept.values["spaces"] = Data("[]".utf8)
        kept.state = Data("engine".utf8)
        XCTAssertEqual(kept.claimed(by: "aaaa"), kept, "the same Mac keeps everything")
        var older = kept
        older.mac = nil
        XCTAssertEqual(older.claimed(by: "bbbb").device, kept.device, "a ledger from before the fingerprint is this Mac's")
        XCTAssertEqual(older.claimed(by: "bbbb").mac, "bbbb")
        XCTAssertEqual(kept.claimed(by: nil), kept, "no fingerprint, nothing to tell")
        let copied = kept.claimed(by: "bbbb")
        XCTAssertNotEqual(copied.device, kept.device, "a copy gets an id of its own")
        XCTAssertFalse(copied.joined, "and joins again")
        XCTAssertNil(copied.state, "with an engine of its own")
        XCTAssertEqual(copied.mac, "bbbb")
        XCTAssertEqual(copied.folders, true)
        XCTAssertEqual(copied.fresh().mac, "bbbb", "turned off and on, it stays this Mac's")
        XCTAssertNotEqual(ThisMac.hash("X"), "X")
        XCTAssertEqual(ThisMac.hash("X").count, 16)
        XCTAssertNotNil(ThisMac.fingerprint, "IOKit tells this Mac")
    }

    func testTwoMacsWithTheSameCopiedLedgerSeeEachOther() async throws {
        // Mac A's ledger, joined, as Migration Assistant copies it to Mac B.
        let other = UUID()
        var old = ICloudLedger(mac: "mac-a")
        old.joined = true
        old.values["device.\(old.device)"] = json(DeviceTabs(name: "A", platform: "mac", at: Date(), tabs: []))
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("icloud-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: file) }
        try JSONEncoder().encode(old).write(to: file)

        // Mac B, launched with sync on: a new id, joining; B's own pins stay.
        let mac = FakeMac(), engine = FakeEngine()
        mac.pinList[first] = [pin("n", "https://notes.example/", id: other)]
        defaults.set(true, forKey: ICloudSync.onKey)
        let sync = ICloudSync(local: mac, defaults: defaults, file: file, available: true, mac: "mac-b") { owner, _ in
            engine.sync = owner
            return engine
        }
        sync.start()
        XCTAssertNotEqual(sync.ledger.device, old.device)
        XCTAssertEqual(sync.ledger.mac, "mac-b")
        XCTAssertNotNil(sync.others[old.device], "A's tabs are another Mac's, not B's own")
        await until { sync.joined }
        XCTAssertEqual(mac.pins(first).map(\.id), [other], "this Mac's pins stay")
        await until { engine.saved.contains(sync.ledger.deviceKey) }
        XCTAssertFalse(engine.deleted.contains("device.\(old.device)"), "Mac A's tabs are left alone")
        // Kept on disk, so the next launch is B again.
        await until { (try? JSONDecoder().decode(ICloudLedger.self, from: Data(contentsOf: file)))?.device == sync.ledger.device }
        sync.turnOff()

        // Mac A itself keeps its id.
        let fileA = FileManager.default.temporaryDirectory.appendingPathComponent("icloud-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: fileA) }
        try JSONEncoder().encode(old).write(to: fileA)
        defaults.set(true, forKey: ICloudSync.onKey)
        let a = ICloudSync(local: FakeMac(), defaults: defaults, file: fileA, available: true, mac: "mac-a") { owner, _ in
            engine.sync = owner
            return engine
        }
        a.start()
        XCTAssertEqual(a.ledger.device, old.device)
        XCTAssertTrue(a.joined)
        a.turnOff()
        // A pair cloned before the fingerprint parts with off and on.
        a.turnOn()
        XCTAssertNotEqual(a.ledger.device, old.device)
        XCTAssertEqual(a.ledger.mac, "mac-a")
        a.turnOff()
    }

    func testTheFolderSyncsIdIsThisMacsOwnToo() {
        let first = Sync.device(in: defaults, mac: "mac-a")
        XCTAssertEqual(Sync.device(in: defaults, mac: "mac-a"), first)
        XCTAssertEqual(Sync.device(in: defaults, mac: nil), first)
        let copied = Sync.device(in: defaults, mac: "mac-b")
        XCTAssertNotEqual(copied, first, "settings copied to another Mac: an id of its own")
        XCTAssertEqual(Sync.device(in: defaults, mac: "mac-b"), copied)
        defaults.removeObject(forKey: Sync.deviceMacKey)
        XCTAssertEqual(Sync.device(in: defaults, mac: "mac-c"), copied, "an id from before the fingerprint stays")
        XCTAssertEqual(defaults.string(forKey: Sync.deviceMacKey), "mac-c")
    }

    // MARK: - every account answer says why (idea 1330)

    func testCloudKitStatusesMapToTheirAccount() {
        XCTAssertEqual(ICloudSync.account(.available, signedInToICloud: true), .signedIn)
        XCTAssertEqual(ICloudSync.account(.noAccount, signedInToICloud: false), .signedOut)
        XCTAssertEqual(ICloudSync.account(.noAccount, signedInToICloud: true), .offForSearch)
        XCTAssertEqual(ICloudSync.account(.restricted, signedInToICloud: false), .restricted)
        XCTAssertEqual(ICloudSync.account(.temporarilyUnavailable, signedInToICloud: false), .needsAttention)
        XCTAssertEqual(ICloudSync.account(.couldNotDetermine, signedInToICloud: false), .unreachable)
        XCTAssertEqual(ICloudSync.account(nil, signedInToICloud: false), .unreachable, "asking failed")
    }

    func testEveryAccountAnswerSaysWhyUnderTheSwitch() async {
        let expected: [(ICloudSync.Account, String)] = [
            (.signedOut, "Sign in to iCloud in System Settings"),
            (.offForSearch, "Turn on iCloud for Lun in System Settings › Apple Account › iCloud"),
            (.restricted, "iCloud is restricted on this Mac"),
            (.needsAttention, "Your Apple Account needs attention in System Settings"),
            (.unreachable, "Couldn't reach iCloud. Trying again."),
        ]
        for (state, line) in expected {
            let engine = FakeEngine()
            engine.state = state
            let sync = make(FakeMac(), engine)
            sync.retryScale = 1000 // no second try during this test
            sync.turnOn()
            await sync.join()
            await until { sync.account == state }
            XCTAssertFalse(sync.joined, "\(state)")
            XCTAssertEqual(engine.fetches, 0, "\(state): nothing fetched or written before signing in")
            XCTAssertEqual(sync.problem, line, "\(state)")
            XCTAssertEqual(sync.summary(folderSyncOn: false, otherwise: "off"), line, "\(state)")
            sync.turnOff()
        }
    }

    func testCouldNotReachTriesAgainGentlyThenJoins() async {
        let engine = FakeEngine()
        engine.state = .unreachable
        let sync = make(FakeMac(), engine)
        sync.retryScale = 0.001 // 30 ms, 60 ms, 120 ms…
        sync.turnOn()
        await until { sync.retries >= 1 }
        XCTAssertEqual(sync.problem, "Couldn't reach iCloud. Trying again.")
        await until { sync.retries >= 3 }
        XCTAssertEqual(sync.retryDelay, 120, "each wait longer than the last")
        XCTAssertEqual(ICloudSync.backoff(0), 30)
        XCTAssertEqual(ICloudSync.backoff(20), 900, "never more than 15 minutes")
        // Never a tight loop: one ask per wait.
        XCTAssertLessThanOrEqual(engine.accountAsks, sync.retries + 1)
        XCTAssertEqual(engine.fetches, 0)

        engine.state = .signedIn
        await until { sync.joined }
        XCTAssertTrue(sync.joined, "reached on a later try")
        XCTAssertNil(sync.problem)
        XCTAssertEqual(sync.retries, 0)
        XCTAssertNil(sync.retryDelay)
        let asks = engine.accountAsks
        try? await Task.sleep(nanoseconds: 300_000_000)
        XCTAssertEqual(engine.accountAsks, asks, "no more tries once joined")
        sync.turnOff()
    }

    func testAccountChangedAndComingBackToTheFrontJoin() async {
        let engine = FakeEngine()
        engine.state = .offForSearch
        let sync = make(FakeMac(), engine)
        sync.turnOn()
        await until { sync.account == .offForSearch }
        XCTAssertFalse(sync.joined)

        // iCloud turned on for Search in System Settings.
        engine.state = .signedIn
        NotificationCenter.default.post(name: .CKAccountChanged, object: nil)
        await until { sync.joined }
        XCTAssertTrue(sync.joined, "joined on CKAccountChanged")
        XCTAssertNil(sync.problem)
        sync.turnOff()

        // The Apple Account needed attention, sorted out while away.
        let other = FakeEngine()
        other.state = .needsAttention
        let again = make(FakeMac(), other)
        again.turnOn()
        await until { again.account == .needsAttention }
        XCTAssertEqual(again.problem, "Your Apple Account needs attention in System Settings")
        other.state = .signedIn
        NotificationCenter.default.post(name: NSApplication.didBecomeActiveNotification, object: nil)
        await until { again.joined }
        XCTAssertTrue(again.joined, "joined when the app came back to the front")
        again.turnOff()
    }

    func testBothSyncsOnSaysWhyICloudIsNotRunning() {
        defaults.set(true, forKey: ICloudSync.onKey)
        let sync = make(FakeMac(), FakeEngine())
        // `start` refuses while the folder sync is on: no engine.
        XCTAssertTrue(sync.on)
        XCTAssertNil(sync.engine)
        XCTAssertEqual(sync.summary(folderSyncOn: true, otherwise: "off"),
                       "Not syncing while Sync Macs through a folder is on. Turn that off")
        XCTAssertEqual(sync.summary(folderSyncOn: false, otherwise: "off"), "Checking iCloud…")
    }

    func testTheRowSaysWhichProfileSyncs() {
        XCTAssertNil(ICloudSync.profileLine(several: false, name: "Personal", elsewhere: false), "one profile: nothing about profiles")
        XCTAssertEqual(ICloudSync.profileLine(several: true, name: "Personal", elsewhere: false), "Syncs the Personal profile")
        XCTAssertEqual(ICloudSync.profileLine(several: true, name: "Me", elsewhere: true),
                       "Syncs the Me profile · Switch to Me to sync")
    }
}
