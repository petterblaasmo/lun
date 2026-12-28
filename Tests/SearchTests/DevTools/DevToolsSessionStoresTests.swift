import XCTest
@testable import Search

/// What a DevTools panel keeps for its session goes when the session closes.
/// Performance's recordings, Sources' open files and Search's fetched ones
/// were each in a static table pruned only as the next DevTools opened, so
/// the last session's stayed until you quit. The package isn't linked into
/// the tests: its source is read, for the next table of that kind.
final class DevToolsSessionStoresTests: XCTestCase {
    func testATableBySessionIsEmptiedWhenTheSessionCloses() throws {
        let sources = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Sources/DevToolsFull", isDirectory: true)
        let table = try NSRegularExpression(pattern: #"static var \w+: \[ObjectIdentifier:"#)
        let tools = try String(contentsOf: sources.appendingPathComponent("DeveloperTools.swift"), encoding: .utf8)
        XCTAssertTrue(tools.contains("DeveloperSessionModels.closed(self)"))
        var read = 0
        for file in try FileManager.default.contentsOfDirectory(at: sources, includingPropertiesForKeys: nil)
        where file.pathExtension == "swift" {
            let text = try String(contentsOf: file, encoding: .utf8)
            read += 1
            guard table.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) != nil else { continue }
            let owners = text.components(separatedBy: "\n").compactMap { line -> String? in
                guard line.hasPrefix("final class "), line.contains("ObservableObject") else { return nil }
                return line.dropFirst("final class ".count).prefix { $0.isLetter || $0.isNumber }.description
            }
            XCTAssertTrue(owners.contains { tools.contains("\($0).closed(self)") },
                          "\(file.lastPathComponent): keep it with DeveloperSessionModels.model(for:), which lets go of it as DevTools closes")
        }
        XCTAssertGreaterThan(read, 50)
    }
}
