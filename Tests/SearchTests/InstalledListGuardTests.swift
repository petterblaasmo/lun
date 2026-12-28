import Foundation
import XCTest
@testable import Search

/// installed.json that doesn't read: set aside, never written over (it took
/// every installed extension with it at the next change).
final class InstalledListGuardTests: XCTestCase {
    private func folder() throws -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("installed-guard-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: url) }
        return url
    }

    private let one = Installed(id: "abcdefghijklmnopabcdefghijklmnop", name: "One", version: "1.0",
                                enabled: true, fromStore: true, permissions: ["storage"])

    func testUnreadableListIsSetAsideAndSurvivesTheNextSave() throws {
        let dir = try folder()
        let file = dir.appendingPathComponent("installed.json")
        let bad = Data(#"[{"id":"abcdefghijklmnopabcdefghijklmnop","name":"One","#.utf8)
        try bad.write(to: file)

        XCTAssertEqual(InstalledList.read(file), [])
        InstalledList.write([one], to: file)

        let names = try FileManager.default.contentsOfDirectory(atPath: dir.path)
        let aside = try XCTUnwrap(names.first { $0.hasPrefix("installed.unreadable-") && $0.hasSuffix(".json") }, "\(names)")
        XCTAssertEqual(try Data(contentsOf: dir.appendingPathComponent(aside)), bad)
        XCTAssertEqual(try JSONDecoder().decode([Installed].self, from: Data(contentsOf: file)), [one])
    }

    func testListThatCantBeSetAsideIsSoBeforeTheNextSave() throws {
        let dir = try folder()
        let file = dir.appendingPathComponent("installed.json")
        let bad = Data("not json".utf8)
        try bad.write(to: file)
        // A folder that takes no rename: the file can't be moved aside.
        try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: dir.path)
        addTeardownBlock { try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: dir.path) }

        XCTAssertEqual(InstalledList.read(file), [])
        InstalledList.write([one], to: file)
        XCTAssertEqual(try Data(contentsOf: file), bad)
        // The folder takes writes again before the next change is saved:
        // only the guard is left to keep the file.
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: dir.path)
        InstalledList.write([one], to: file)
        XCTAssertEqual(try JSONDecoder().decode([Installed].self, from: Data(contentsOf: file)), [one])
        let aside = try FileManager.default.contentsOfDirectory(atPath: dir.path).filter { $0.hasPrefix("installed.unreadable-") }
        XCTAssertEqual(try aside.map { try Data(contentsOf: dir.appendingPathComponent($0)) }, [bad])
    }

    func testFirstLaunchWithNoFileStartsEmptyAndWrites() throws {
        let dir = try folder()
        let file = dir.appendingPathComponent("Extensions/installed.json")
        XCTAssertEqual(InstalledList.read(file), [])
        InstalledList.write([one], to: file)
        XCTAssertEqual(try JSONDecoder().decode([Installed].self, from: Data(contentsOf: file)), [one])
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: file.deletingLastPathComponent().path), ["installed.json"])
    }

    func testReadableListReadsAsIs() throws {
        let dir = try folder()
        let file = dir.appendingPathComponent("installed.json")
        try JSONEncoder().encode([one]).write(to: file)
        XCTAssertEqual(InstalledList.read(file), [one])
    }
}
