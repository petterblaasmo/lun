import XCTest

/// The app people download is built without the bench (BENCH). The unit
/// tests, GitHub and every debug build have it, so none of them would see
/// that a release doesn't compile. This reads the sources instead: what a
/// release compiles may only name what is there without the bench
/// (BenchShared.swift). shipped.yml compiles the real thing at night.
final class BenchOutOfReleaseTests: XCTestCase {
    private typealias Source = (file: String, text: String)

    private struct Line {
        let number: Int, text: String
        /// Compiled in a dev build, and in a release.
        let dev: Bool, release: Bool
    }

    /// Every line but the comments, and which builds have it.
    private static func lines(of text: String) -> [Line] {
        // Each #if the line is in: whether a dev build and a release go in.
        var open: [(dev: Bool, release: Bool, bench: Bool)] = []
        var dev = true, release = true
        var found: [Line] = []
        for (index, raw) in text.split(separator: "\n", omittingEmptySubsequences: false).enumerated() {
            let line = raw.drop { $0 == " " }
            if line.isEmpty || line.hasPrefix("//") { continue }
            guard line.first == "#" else {
                found.append(Line(number: index + 1, text: String(raw), dev: dev, release: release))
                continue
            }
            if line.hasPrefix("#if") {
                let bench = line == "#if BENCH", without = line == "#if !BENCH"
                open.append((!without, !bench, bench || without))
            } else if line.hasPrefix("#else"), let last = open.last, last.bench {
                open[open.count - 1] = (!last.dev, !last.release, true)
            } else if line.hasPrefix("#endif") {
                _ = open.popLast()
            }
            dev = open.allSatisfy(\.dev)
            release = open.allSatisfy(\.release)
        }
        return found
    }

    private static func matches(_ pattern: String, in text: String) -> [[String?]] {
        let wanted = try! NSRegularExpression(pattern: pattern)
        return wanted.matches(in: text, range: NSRange(text.startIndex..., in: text)).map { match in
            (1..<match.numberOfRanges).map { Range(match.range(at: $0), in: text).map { String(text[$0]) } }
        }
    }

    /// The type a line declares or extends, out at the left edge.
    private static func type(on line: String) -> (name: String, new: Bool)? {
        guard let first = line.first, first != " ", first != "}" else { return nil }
        let pattern = #"^(?:@\w+ )*(?:(?:final|public|internal|fileprivate|private|indirect) )*(class|struct|enum|actor|protocol|extension|typealias) (\w+)"#
        guard let found = matches(pattern, in: line).first, let kind = found[0], let name = found[1] else { return nil }
        return (name, kind != "extension")
    }

    /// Where a release would stop: each use, in code it compiles, of a type
    /// only dev builds have, or of something its stand-in lacks.
    private static func missing(in sources: [Source]) -> [String] {
        // What only dev builds have, and what stands in for it.
        var bench: Set<String> = [], standIns: Set<String> = []
        for source in sources where source.text.contains("BENCH\n") {
            for line in lines(of: source.text) where line.dev != line.release {
                guard let type = type(on: line.text), type.new else { continue }
                if line.dev { bench.insert(type.name) } else { standIns.insert(type.name) }
            }
        }
        guard !bench.isEmpty else { return [] }
        let names = #"(?<![\w.])("# + bench.sorted().joined(separator: "|") + #")\b(?:\.(\w+))?"#
        let named = try! NSRegularExpression(pattern: names)
        let read = sources.filter { named.firstMatch(in: $0.text, range: NSRange($0.text.startIndex..., in: $0.text)) != nil }
            .map { (file: $0.file, lines: lines(of: $0.text).filter(\.release)) }

        var members: [String: Set<String>] = [:]
        for source in read {
            var inside = ""
            for line in source.lines {
                if let type = type(on: line.text) { inside = type.name }
                guard bench.contains(inside), line.text.contains("static ") else { continue }
                for found in matches(#"\bstatic (?:func|var|let) (\w+)"#, in: line.text) {
                    members[inside, default: []].insert(found[0] ?? "")
                }
            }
        }
        var found: [String] = []
        for source in read {
            for line in source.lines where bench.contains(where: line.text.contains) {
                if let type = type(on: line.text), bench.contains(type.name) { continue }
                // Not what it says in quotes, nor in a comment after it.
                let code = line.text.replacingOccurrences(of: #""(?:\\.|[^"\\])*""#, with: "\"\"", options: .regularExpression)
                    .components(separatedBy: "//")[0]
                for use in matches(names, in: code) {
                    guard let type = use[0] else { continue }
                    let member = use[1]
                    if standIns.contains(type), member.map({ members[type]?.contains($0) == true }) ?? true { continue }
                    found.append("\(source.file):\(line.number) \(type)\(member.map { ".\($0)" } ?? "")")
                }
            }
        }
        return found.sorted()
    }

    private static func sources() throws -> [Source] {
        let folder = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Sources/Search", isDirectory: true)
        return try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
            .filter { $0.pathExtension == "swift" }
            .map { ($0.lastPathComponent, try String(contentsOf: $0, encoding: .utf8)) }
    }

    func testAReleaseHasAllItNamesOfTheBench() throws {
        let sources = try Self.sources()
        XCTAssertGreaterThan(sources.count, 100, "Sources/Search was read")
        XCTAssertEqual(Self.missing(in: sources), [], """
            A release is built without the bench, and would not compile. For each of these, either give the name a stand-in that does \
            nothing in Sources/Search/BenchShared.swift, or, where all around it is only for a probe, put it in #if BENCH … #endif.
            """)
    }

    /// Bench.swift, and what its verbs keep in files of their own: by the
    /// name, so that the next one isn't forgotten.
    private static func isBenchs(_ file: String) -> Bool {
        file != "BenchShared.swift" && (file.hasPrefix("Bench") || file.hasSuffix("Bench.swift") || file.hasSuffix("Frames.swift"))
    }

    /// The whole of each file, so nothing in it is left in a release.
    func testTheBenchIsInDevBuildsOnly() throws {
        let files = try Self.sources().filter { Self.isBenchs($0.file) }
        XCTAssertGreaterThan(files.count, 5)
        for (file, text) in files {
            XCTAssertEqual(Self.lines(of: text).filter(\.release).map(\.text).prefix(1), [],
                           "\(file) is only for the probes: put #if BENCH on its first line and #endif on its last")
        }
    }

    func testItWouldFindOne() {
        let bench = (file: "Bench.swift", text: """
            #if BENCH
            @MainActor
            final class Bench {
                static func count(_ name: String) {}
                static func press() {}
            }
            enum BenchScript {
                static func run() {}
            }
            #endif

            """)
        let shared = (file: "BenchShared.swift", text: """
            extension Bench {
                static func short() {}
            }
            #if !BENCH
            enum Bench {
                static func count(_ name: String) {}
            }
            #endif

            """)
        func missing(_ text: String) -> [String] { Self.missing(in: [bench, shared, (file: "Side.swift", text: text)]) }
        XCTAssertEqual(missing("Bench.count(\"row\"); Bench.short()"), [])
        XCTAssertEqual(missing("// Bench.press()\nlet words = \"Bench.press\" // Bench.press\nother.Bench.press()"), [])
        XCTAssertEqual(missing("a()\nBench.press()"), ["Side.swift:2 Bench.press"])
        XCTAssertEqual(missing("BenchScript.run()"), ["Side.swift:1 BenchScript.run"])
        XCTAssertEqual(missing("enum Verb { static let all = BenchScript.run }"), ["Side.swift:1 BenchScript.run"])
        XCTAssertEqual(missing("#if BENCH\nBench.press()\n#endif"), [])
        XCTAssertEqual(missing("#if BENCH\n#else\nBench.press()\n#endif"), ["Side.swift:3 Bench.press"])
        XCTAssertEqual(missing("#if DEBUG\nBench.press()\n#endif"), ["Side.swift:2 Bench.press"])
    }
}
