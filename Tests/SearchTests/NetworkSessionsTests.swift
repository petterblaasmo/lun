import XCTest

/// Everything Lun asks the network itself goes through the proxy. Read from
/// the sources, as a session made without it works just as well: live
/// folders asked their feeds directly for months with a proxy on, and only
/// the feed's server could have told.
///
/// A session's configuration is made, then stamped (ProxyNetwork.stamp),
/// then used. One that isn't stamped, or is stamped with no space's route,
/// stands in a list below with the reason, and how many the file may have, so
/// a second one there is a new question.
final class NetworkSessionsTests: XCTestCase {
    private struct Excuse {
        let count: Int
        let why: String
        init(_ count: Int, _ why: String) { self.count = count; self.why = why }
    }

    /// Made and never stamped where it is made.
    private let unstamped: [String: Excuse] = [
        "LocalServers.swift": .init(1, "a server on this Mac, a redirect anywhere else refused"),
        "DevServerWait.swift": .init(1, "a server on this Mac, no redirect followed"),
        "ExtensionSocket.swift": .init(1, "stamped where its one session is made, just above"),
    ]

    /// Stamped with the browser's way, no space's: asked for no page.
    private let routeless: [String: Excuse] = [
        "Proxy.swift": .init(1, "ProxyNetwork.session, for the ones under it"),
        "WhatsNew.swift": .init(1, "whether the changelog is out: Lun's own site"),
        "DevToolsPackages.swift": .init(1, "a package's download, from Lun's own feed"),
        "Crx.swift": .init(1, "an extension from the Web Store, which every space shares"),
        "Extensions.swift": .init(1, "the Web Store's list of updates"),
        "FilterListNews.swift": .init(1, "newer ad lists, which every space shares"),
        "Updater.swift": .init(2, "Lun's own updates"),
    ]

    /// Ways to the network that take no configuration to stamp.
    private let others: [String: Excuse] = [
        "DeveloperNetworkMediaPreview.swift": .init(2, "a file of its own, written from the answer WebKit kept"),
        "ExtensionProxy.swift": .init(6, "the relay an extension's proxy runs in: it is the way out"),
    ]

    // MARK: - the sources

    func testEverySessionIsGivenTheProxy() throws {
        try check(Self.unstamped, against: unstamped, "Made without ProxyNetwork.stamp: it would go around a proxy")
    }

    func testASessionWithoutASpacesRouteSaysWhy() throws {
        try check(Self.routeless, against: routeless, "Goes the browser's way: give it the route of the space it is asked for")
    }

    func testNothingElseReachesTheNetwork() throws {
        try check(Self.others, against: others, "Takes no proxy: use a session that ProxyNetwork.stamp has seen")
    }

    private func check(_ find: (String) -> [Int], against allowed: [String: Excuse], _ message: String,
                       line: UInt = #line) throws {
        for (name, text) in try sources() {
            let found = find(text)
            guard found.count > allowed[name]?.count ?? 0 else { continue }
            let excused = allowed[name].map { "\($0.count) excused (\($0.why))" } ?? "none excused"
            XCTFail("\(name), line \(found.map(String.init).joined(separator: ", ")): \(message). \(excused).", line: line)
        }
    }

    /// Every target's, each once: Shared and AuditShared are links to
    /// folders already read.
    private func sources() throws -> [(String, String)] {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Sources", isDirectory: true)
        let files = try XCTUnwrap(FileManager.default.enumerator(at: root, includingPropertiesForKeys: nil))
        let read = try files.compactMap { $0 as? URL }.filter { $0.pathExtension == "swift" }
            .map { ($0.lastPathComponent, try String(contentsOf: $0, encoding: .utf8)) }
        XCTAssertGreaterThan(read.count, 100, "the sources weren't found")
        return read
    }

    // MARK: - what is looked for

    /// The code of each line, its comment left out.
    private static func code(_ text: String) -> [String] {
        text.components(separatedBy: "\n").map { line in
            line.trimmingCharacters(in: .whitespaces).hasPrefix("//") ? "" : line
        }
    }

    private static func has(_ line: String, _ pattern: String) -> Bool {
        line.range(of: pattern, options: .regularExpression) != nil
    }

    /// The lines that make a configuration nothing stamps before the next is
    /// made, or within thirty lines, more than any of Lun's takes to write.
    private static func unstamped(_ text: String) -> [Int] {
        let lines = code(text)
        let made = lines.indices.filter {
            has(lines[$0], #"URLSessionConfiguration\s*\.\s*(default|ephemeral|background)"#)
                || has(lines[$0], #"URLSession\(\s*configuration:\s*\.(default|ephemeral|background)"#)
                || has(lines[$0], #"URLSessionConfiguration\(\)"#)
        }
        return made.enumerated().compactMap { index, start in
            let end = min(start + 30, index + 1 < made.count ? made[index + 1] : lines.count, lines.count)
            return lines[start..<end].contains { has($0, #"\bstamp\("#) } ? nil : start + 1
        }
    }

    /// ProxyNetwork's own `stamp`, by its full name or, inside it, by the bare
    /// one: other types have a `stamp` too (a date's, in Backups).
    private static func routeless(_ text: String) -> [Int] {
        code(text).enumerated().compactMap { index, line in
            has(line, #"(\bProxyNetwork\.|(?<![.\w])(?<!func ))stamp\([^,()]*\)"#) || has(line, #"ProxyNetwork\.session\b"#) ? index + 1 : nil
        }
    }

    /// `URLSession.shared`, a player or a picture given an address, and the
    /// layers under URLSession. A file read with `contentsOf:` can't be told
    /// from an address by its line, but one made from words on the spot can.
    private static func others(_ text: String) -> [Int] {
        code(text).enumerated().compactMap { index, line in
            has(line, #"URLSession\s*\.\s*shared"#)
                || has(line, #"\bAVPlayer(Item)?\(url:|\bAVURLAsset\(|\bAVAsset\(url:"#)
                || has(line, #"\bAsyncImage\(|\bLPMetadataProvider\b|\bNSImage\(byReferencing:"#)
                || has(line, #"\bNSURLConnection\b|\bCFReadStreamCreateForHTTP|\bCFStreamCreatePairWithSocketToHost|\bgetaddrinfo\("#)
                || has(line, #"\bNWConnection\("#)
                || has(line, #"contentsOf:\s*URL\(string:"#) ? index + 1 : nil
        }
    }

    // MARK: - that it would be seen

    func testASessionLeftOutIsFound() {
        let direct = """
        private static let session: URLSession = {
            let config = URLSessionConfiguration.ephemeral
            config.urlCache = nil
            return URLSession(configuration: config)
        }()
        """
        XCTAssertEqual(Self.unstamped(direct), [2])
        XCTAssertEqual(Self.unstamped("let session = URLSession(configuration: .default)"), [1])
        let stamped = direct.replacingOccurrences(of: "config.urlCache = nil", with: "ProxyNetwork.stamp(config, route: route)")
        XCTAssertEqual(Self.unstamped(stamped), [])
        XCTAssertEqual(Self.routeless(stamped), [])
        XCTAssertEqual(Self.unstamped(direct + "\n" + stamped), [2], "another's stamp doesn't count")
        XCTAssertEqual(Self.unstamped("// a URLSessionConfiguration.default of old"), [])
        XCTAssertEqual(Self.routeless("ProxyNetwork.stamp(config)"), [1])
        XCTAssertEqual(Self.routeless("            stamp(configuration)"), [1], "within ProxyNetwork")
        XCTAssertEqual(Self.routeless("if stale { ProxyNetwork.stamp(config) }"), [1])
        XCTAssertEqual(Self.routeless("let name = Self.stamp(date)"), [], "another type's")
        XCTAssertEqual(Self.routeless("private static func stamp(_ date: Date) -> String {"), [])
        XCTAssertEqual(Self.routeless("try await ProxyNetwork.session.data(for: request)"), [1])
        XCTAssertEqual(Self.others("let task = URLSession.shared.dataTask(with: url)"), [1])
        XCTAssertEqual(Self.others("let data = try? Data(contentsOf: URL(string: address)!)"), [1])
        XCTAssertEqual(Self.others("view.player = AVPlayer(url: address)"), [1])
        XCTAssertEqual(Self.others("let data = try? Data(contentsOf: file)"), [])
    }
}
