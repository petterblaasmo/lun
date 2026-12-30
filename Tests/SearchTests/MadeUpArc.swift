import Foundation
@testable import Search

/// A made-up Arc for the tests that bring one over: its sidebar in Arc's own
/// shape, written into the test world's Import folder with profiles beside
/// it, so it is found and read as a real one is. Every page is its title at
/// example.com.
enum MadeUpArc {
    indirect enum Node {
        /// `active`, `created`: Arc's own times, seconds since 2001.
        case tab(String, name: String? = nil, active: Double? = nil, created: Double? = nil, at: String? = nil)
        case folder(String, [Node])
        case split([Node])
        /// A tab group, which Arc leaves unnamed until it is given a name.
        case group(String?, [Node])
    }

    /// How a space names its containers: a string before each id, as Arc
    /// wrote it, or an object keyed by the label, as it does lately.
    enum Labels { case strings, objects }

    struct Space {
        var name: String
        var profile = "Default"
        var emoji: String? = nil
        var labels = Labels.objects
        var pinned: [Node] = []
        var today: [Node] = []
    }

    static func url(_ title: String) -> URL {
        URL(string: "https://\(title.lowercased().replacingOccurrences(of: " ", with: "-")).example.com/")!
    }

    /// What Arc can leave beside the container with the spaces in it: one
    /// space nobody named, with nothing in it.
    static var stub: [String: Any] {
        let box: [String: Any] = ["id": "stub-today", "childrenIds": [String](), "data": ["itemContainer": [String: Any]()]]
        let space: [String: Any] = ["id": "stub-space", "profile": ["default": true], "customInfo": [String: Any](),
                                    "containerIDs": ["unpinned", "stub-today"],
                                    "newContainerIDs": [["unpinned": ["_0": ["shared": [String: Any]()]]], "stub-today"] as [Any]]
        return ["spaces": ["stub-space", space] as [Any], "items": ["stub-today", box] as [Any], "topAppsContainerIDs": [Any]()]
    }

    /// `favourites`: by profile folder, their titles. `before`, `after`: the
    /// containers around the one these spaces are in.
    static func sidebar(_ spaces: [Space], favourites: [(profile: String, titles: [String])] = [],
                        before: [[String: Any]] = [], after: [[String: Any]] = []) throws -> Data {
        var items: [[String: Any]] = []
        var made = 0
        func id(_ kind: String) -> String { made += 1; return "\(kind)-\(made)" }

        func add(_ nodes: [Node], under parent: String) -> [String] {
            nodes.map { node in
                switch node {
                case .tab(let title, let name, let active, let created, let at):
                    let own = id("tab")
                    var tab: [String: Any] = ["savedURL": at ?? url(title).absoluteString, "savedTitle": title]
                    if let active { tab["timeLastActiveAt"] = active }
                    var item: [String: Any] = ["id": own, "parentID": parent, "childrenIds": [] as [String], "data": ["tab": tab]]
                    if let name { item["title"] = name }
                    if let created { item["createdAt"] = created }
                    items.append(item)
                    return own
                case .folder(let title, let inside): return box("list", title, inside, under: parent)
                case .split(let inside): return box("splitView", nil, inside, under: parent)
                case .group(let title, let inside): return box("tabGroup", title, inside, under: parent)
                }
            }
        }
        func box(_ kind: String, _ title: String?, _ inside: [Node], under parent: String) -> String {
            let own = id(kind)
            var item: [String: Any] = ["id": own, "parentID": parent, "data": [kind: [String: Any]()]]
            if let title { item["title"] = title }
            item["childrenIds"] = add(inside, under: own)
            items.append(item)
            return own
        }
        func container(_ nodes: [Node]) -> String {
            let own = id("container")
            items.append(["id": own, "childrenIds": add(nodes, under: own), "data": ["itemContainer": [String: Any]()]])
            return own
        }
        func profile(_ folder: String) -> [String: Any] {
            folder == "Default" ? ["default": true] : ["custom": ["_0": ["machineID": "made-up", "directoryBasename": folder]]]
        }

        var listed: [Any] = []
        for space in spaces {
            let own = id("space")
            let pinned = container(space.pinned), today = container(space.today)
            var entry: [String: Any] = ["id": own, "title": space.name, "profile": profile(space.profile)]
            if let emoji = space.emoji { entry["customInfo"] = ["iconType": ["emoji_v2": emoji]] }
            switch space.labels {
            // Today before the pinned ones, which Arc writes either way round.
            case .strings: entry["containerIDs"] = ["unpinned", today, "pinned", pinned]
            case .objects:
                let none = [String: Any]()
                entry["newContainerIDs"] = [["pinned": none], pinned, ["unpinned": none], today] as [Any]
            }
            listed += [own, entry] as [Any]
        }
        var tops: [Any] = []
        for (folder, titles) in favourites { tops += [profile(folder), container(titles.map { .tab($0) })] as [Any] }
        let main: [String: Any] = ["items": items.flatMap { [$0["id"] as Any, $0] }, "spaces": listed, "topAppsContainerIDs": tops]
        return try JSONSerialization.data(withJSONObject: ["sidebar": ["containers": before + [["global": [String: Any]()], main] + after]])
    }

    /// The browser itself, with its profiles by folder and name, the most
    /// recent of them, and one bookmark each. Undone by `remove`.
    static func install(_ sidebar: Data, profiles: [String: String] = ["Default": "Personal"], usual: String = "Default") throws {
        remove()
        let data = Chromium.base.appendingPathComponent("Arc/User Data", isDirectory: true)
        for (folder, name) in profiles {
            let profile = data.appendingPathComponent(folder, isDirectory: true)
            try FileManager.default.createDirectory(at: profile, withIntermediateDirectories: true)
            let bar: [String: Any] = ["children": [["type": "url", "name": "\(name) bookmark", "url": url("\(name) bookmark").absoluteString]]]
            let none: [String: Any] = ["children": [] as [Any]]
            try JSONSerialization.data(withJSONObject: ["roots": ["bookmark_bar": bar, "other": none, "synced": none]])
                .write(to: profile.appendingPathComponent("Bookmarks"))
        }
        let state: [String: Any] = ["profile": ["last_used": usual, "info_cache": profiles.mapValues { ["name": $0] }]]
        try JSONSerialization.data(withJSONObject: state).write(to: data.appendingPathComponent("Local State"))
        try sidebar.write(to: Arc.file)
    }

    static func remove() {
        try? FileManager.default.removeItem(at: Chromium.base.appendingPathComponent("Arc"))
    }

    static var source: ImportSource? { ImportSource.installed().first { $0.name == "Arc" } }
}
