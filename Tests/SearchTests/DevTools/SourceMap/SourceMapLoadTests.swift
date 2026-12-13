import Foundation
import XCTest

/// Developer Tools Full's source map parsing (DeveloperSourceMap.swift,
/// linked in beside this file, so it runs without a built package): a large
/// app's map parses off the main thread without stalling it, and a map that
/// names many sources reads in time that grows with their number, not its
/// square (#1475).
@MainActor
final class SourceMapLoadTests: XCTestCase {
    /// About 3 KB of mappings per source, ignore list and all, as a large app's map has.
    static func map(sources: Int, segments: Int = 600) -> String {
        let rest = String(repeating: ",CAAC", count: segments - 1)
        let json: [String: Any] = [
            "version": 3,
            "sources": (0..<sources).map { "src/module\($0).js" },
            "mappings": (0..<sources).map { ($0 == 0 ? "AAAA" : "ACAA") + rest }.joined(separator: ";"),
            "ignoreList": Array(0..<min(50, sources)),
        ]
        let data = (try? JSONSerialization.data(withJSONObject: json)) ?? Data()
        return String(decoding: data, as: UTF8.self)
    }

    func testTheQueueParsesOffTheMainThread() async throws {
        let text = Self.map(sources: 3)
        let (main, map) = try await DeveloperSourceMapQueue.shared.run {
            (Thread.isMainThread, try DeveloperSourceMap(text: text, mapURL: nil, scriptURL: "https://a.test/app.js"))
        }
        XCTAssertFalse(main)
        XCTAssertEqual(map.sources, (0..<3).map { "https://a.test/src/module\($0).js" })
    }

    /// An inline map, as a data: URL, decoded and parsed on the queue while
    /// the main thread ticks: its longest gap is a tick, not the parse.
    func testALargeInlineMapDoesNotStallTheMainThread() async throws {
        let sources = 2000
        let inline = "data:application/json;base64," + Data(Self.map(sources: sources).utf8).base64EncodedString()
        let ticker = Task { @MainActor () -> Duration in
            var last = ContinuousClock.now, longest = Duration.zero
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(2))
                let now = ContinuousClock.now
                longest = max(longest, now - last)
                last = now
            }
            return longest
        }
        let started = ContinuousClock.now
        let map = try await DeveloperSourceMapQueue.shared.run { () -> DeveloperSourceMap? in
            guard let text = DeveloperSourceMapURL.decodeData(inline) else { return nil }
            return try DeveloperSourceMap(text: text, mapURL: nil, scriptURL: "https://a.test/app.js")
        }
        let took = ContinuousClock.now - started
        ticker.cancel()
        let longest = await ticker.value
        print("SourceMapLoadTests: \(inline.utf8.count / 1_000_000) MB inline map parsed in \(took), "
              + "longest main-thread gap \(longest)")
        XCTAssertEqual(map?.sources.count, sources)
        XCTAssertEqual(map?.mappings.count, sources * 600)
        XCTAssertEqual(map?.ignoredSourceURLs.count, 50)
        // The parse takes far longer than this; a tick on a busy runner doesn't.
        XCTAssertLessThan(longest, took / 2, "the main thread stopped for the parse")
    }

    /// Four times the sources take about four times as long: a search of
    /// `sources` per entry made it sixteen.
    func testManySourcesReadInLinearTime() throws {
        func best(_ sources: Int) throws -> Double {
            let text = Self.map(sources: sources, segments: 1)
            var fastest = Double.infinity
            for _ in 0..<3 {
                let started = DispatchTime.now().uptimeNanoseconds
                let map = try DeveloperSourceMap(text: text, mapURL: "https://a.test/app.js.map", scriptURL: nil)
                fastest = min(fastest, Double(DispatchTime.now().uptimeNanoseconds - started))
                XCTAssertEqual(map.sources.count, sources)
            }
            return fastest
        }
        let small = try best(5000), large = try best(20000)
        print("SourceMapLoadTests: 5,000 sources \(Int(small / 1e6)) ms, 20,000 \(Int(large / 1e6)) ms")
        XCTAssertLessThan(large / small, 8, "reading sources grows faster than their number")
    }

    /// A source named twice, by two sections of an index map, keeps one
    /// index and the first content it was given.
    func testASourceNamedTwiceKeepsOneIndex() throws {
        let text = """
            {"version":3,"sections":[
              {"offset":{"line":0,"column":0},"map":{"version":3,"sources":["a.js","b.js"],
                "sourcesContent":[null,"b"],"mappings":"AAAA,CCAA"}},
              {"offset":{"line":1,"column":0},"map":{"version":3,"sources":["b.js","a.js"],
                "sourcesContent":["b2","a"],"mappings":"AAAA,CCAA"}}]}
            """
        let map = try DeveloperSourceMap(text: text, mapURL: "https://a.test/x.map", scriptURL: nil)
        XCTAssertEqual(map.sources, ["https://a.test/a.js", "https://a.test/b.js"])
        XCTAssertEqual(map.content(of: "https://a.test/a.js"), "a")
        XCTAssertEqual(map.content(of: "https://a.test/b.js"), "b")
        XCTAssertEqual(map.mappings.map(\.source), [0, 1, 1, 0])
    }
}
