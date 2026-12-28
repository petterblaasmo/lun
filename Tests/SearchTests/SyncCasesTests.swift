import XCTest
@testable import Search

/// How two devices' lists are met (SYNC.md, "Rules"), as cases in JSON that
/// the iPhone's tests can run too: Tests/sync-cases, whose README has the
/// format. This runs them through the Mac's own merging, and holds the page's
/// shapes to the types.
final class SyncCasesTests: XCTestCase {
    private static let root = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()

    private struct Case {
        var name: String
        /// Nil: none known, as while joining.
        var base: Data?
        var ours: Data, theirs: Data
        var theirsNewer: Bool
        var merged: Data
        /// The space's pins, for where a pin folder stands (`pinsAbove`).
        var pins: Set<UUID>
    }

    private func cases(_ file: String) throws -> [Case] {
        let url = Self.root.appendingPathComponent("Tests/sync-cases/\(file).json")
        let list = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [[String: Any]], "\(file).json is a list of cases")
        XCTAssertFalse(list.isEmpty, "\(file).json has no cases")
        XCTAssertEqual(Set(list.map { $0["name"] as? String ?? "" }).count, list.count, "\(file).json: each case has a name of its own")
        return try list.map { one in
            let name = one["name"] as? String ?? "a case with no name"
            func records(_ key: String) throws -> Data {
                try JSONSerialization.data(withJSONObject: XCTUnwrap(one[key] as? [[String: Any]], "\(file), \(name): “\(key)” is a list"))
            }
            // A word misspelt would leave a rule untested and nobody told.
            let words = ["name", "base", "ours", "theirs", "theirsNewer", "merged"] + (file == "pinfolders" ? ["pins"] : [])
            XCTAssertEqual(Set(one.keys), Set(words), "\(file), \(name)")
            return try Case(name: name, base: one["base"] is NSNull ? nil : records("base"), ours: records("ours"), theirs: records("theirs"),
                            theirsNewer: XCTUnwrap(one["theirsNewer"] as? Bool, "\(file), \(name)"), merged: records("merged"),
                            pins: Set((one["pins"] as? [String] ?? []).compactMap(UUID.init(uuidString:))))
        }
    }

    /// Every case in `file`, merged and then written as the record goes up:
    /// `up` lays this Mac's fields over the versions it has read. With no
    /// base, joining (`join`) has to come to the same as the merge.
    private func run<Item: Decodable>(_ file: String, merge: (Case, _ theirs: [Item], _ ours: [Item], _ base: [Item]?) -> [Item],
                                      join: (_ theirs: [Item], _ ours: [Item]) -> [Item], up: (Case, [Item]) -> Data?) throws {
        func text(_ data: Data?) -> String { data.flatMap(ICloudMerge.canonical).map { String(decoding: $0, as: UTF8.self) } ?? "nothing" }
        for one in try cases(file) {
            func list(_ data: Data) throws -> [Item] {
                try XCTUnwrap(ICloudMerge.decode([Item].self, data), "\(file), \(one.name): \(text(data)) doesn't read")
            }
            let theirs = try list(one.theirs), ours = try list(one.ours), base = try one.base.map(list)
            XCTAssertEqual(text(up(one, merge(one, theirs, ours, base))), text(one.merged), "\(file), \(one.name)")
            if base == nil { XCTAssertEqual(text(up(one, join(theirs, ours))), text(one.merged), "\(file), joining, \(one.name)") }
        }
    }

    func testBookmarks() throws {
        try run("bookmarks", merge: { ICloudMerge.merge(bookmarks: $1, ours: $2, base: $3 ?? [], theirsNewer: $0.theirsNewer) },
                join: { ICloudMerge.union(bookmarks: $0, $1) },
                up: { ICloudMerge.outgoing($1, over: ICloudMerge.together($0.base, $0.theirs), shape: .bookmarks) })
    }

    func testPins() throws {
        try run("pins", merge: { one, theirs, ours, base in
            let theirs = ICloudMerge.carryRows(theirs, raw: one.theirs, local: ours)
            return ICloudMerge.merge(pins: theirs, ours: ours, base: base, theirsNewer: one.theirsNewer)
        }, join: { ICloudMerge.union(pins: $0, $1) }, up: { one, met in
            let over = ICloudMerge.together(one.ours, one.theirs)
            return ICloudMerge.outgoing(ICloudMerge.forCloud(met, over: over), over: over, shape: .pins)
        })
    }

    func testPinFolders() throws {
        try run("pinfolders", merge: { ICloudMerge.merge(folders: $1, ours: $2, base: $3, theirsNewer: $0.theirsNewer, pins: $0.pins) },
                join: { ICloudMerge.adopt(folders: $0, local: $1, joining: true) },
                up: { one, met in
            let over = ICloudMerge.together(one.ours, one.theirs)
            return ICloudMerge.outgoing(ICloudMerge.forCloud(met, over: over, pins: one.pins), over: over, shape: .folders)
        })
    }

    func testSpaces() throws {
        try run("spaces", merge: { ICloudMerge.merge(spaces: $1, ours: $2, base: $3, theirsNewer: $0.theirsNewer) },
                join: { ICloudMerge.union(spaces: $0, $1) },
                up: { ICloudMerge.outgoing($1.map(ICloudMerge.forCloud), over: $0.theirs, shape: .spaces) })
    }

    // MARK: - the page

    /// SYNC.md's "Shapes" names the fields each type writes, and no others:
    /// it is what the iPhone is written from.
    func testThePageNamesTheFieldsTheTypesWrite() throws {
        let page = try String(contentsOf: Self.root.appendingPathComponent("SYNC.md"), encoding: .utf8)
        let block = try XCTUnwrap(page.components(separatedBy: "\n## Shapes\n").last?.components(separatedBy: "```").dropFirst().first)
        var said: [String: Set<String>] = [:]
        for shape in block.matches(of: #/(\w+)\s*\{([^}]*)\}/#) {
            said[String(shape.output.1)] = Set(shape.output.2.matches(of: #/(\w+):/#).map { String($0.output.1) })
        }

        func fields<T: Encodable>(_ value: T) throws -> Set<String> {
            let object = try JSONSerialization.jsonObject(with: XCTUnwrap(ICloudMerge.encode(value)))
            return Set(try XCTUnwrap(object as? [String: Any]).keys)
        }
        let id = UUID(), now = Date()
        // Not `size` and `stacked`: only a pair every space shows has them,
        // and those stay on this Mac.
        let pin = PinDef(id: id, letter: "a", home: "h", title: "t", name: "n", listed: true, folder: id, pair: id, titled: true)
        var space = Space(id: id, name: "n", colour: 1, icon: "i", sharesSignIns: true, downloads: "/d", profile: id)
        space.gradient = SpaceGradient(colours: ["#000000", "#FFFFFF"])
        space.strength = .vivid
        space.dial = SpaceStrength(0.9)
        space.ownColour = "#336699"
        space.grain = SpaceGrain(0.5)
        space.appearance = .dark
        let page1 = DeviceTabs.Page(url: "u", title: "t", group: id)
        let group = DeviceTabs.Group(id: id, name: "n", colour: 1, collapsed: true, parent: id)
        let place = DeviceHistory.Place(url: "u", title: "t", count: 1, last: now)
        XCTAssertEqual(said, [
            "PinDef": try fields(pin),
            "PinFolder": try fields(ICloudMerge.CloudFolder(id: id, name: "n", parent: id, feed: URL(string: "https://f.example/"), pinsAbove: [id])),
            "Bookmark": try fields(Bookmark(title: "t", url: "u", children: [])),
            "Space": try fields(ICloudMerge.forCloud(space)),
            "SpaceGradient": try fields(XCTUnwrap(space.gradient)),
            "DeviceTabs": try fields(DeviceTabs(name: "n", platform: "macos", at: now, tabs: [page1], groups: [group])),
            "Page": try fields(page1),
            "Group": try fields(group),
            "DeviceHistory": try fields(DeviceHistory(name: "n", at: now, places: [place])),
            "Place": try fields(place),
            "SharedSettings": try fields(SharedSettings(engine: "e", custom: "c", suggest: "s", look: "l")),
        ])
    }
}
