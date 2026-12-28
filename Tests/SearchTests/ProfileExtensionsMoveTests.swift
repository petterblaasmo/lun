import Foundation
import XCTest
@testable import Search

/// Each profile has its own extensions in Lun, with no switch (#1678): the
/// profiles there before get a copy of Personal's once, a profile made
/// after gets none, and Personal's own are left as they were.
@available(macOS 15.4, *)
@MainActor
final class ProfileExtensionsMoveTests: XCTestCase {
    private var top: URL!
    private var personal: URL { top.appendingPathComponent("Extensions", isDirectory: true) }
    private var suites: [String] = []

    override func setUp() async throws {
        top = FileManager.default.temporaryDirectory.appendingPathComponent("profile-move-\(UUID())", isDirectory: true)
        try FileManager.default.createDirectory(at: personal, withIntermediateDirectories: true)
    }

    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: top)
        for name in suites { UserDefaults.standard.removePersistentDomain(forName: name) }
    }

    private func root(_ profile: UUID) -> URL {
        top.appendingPathComponent("ProfileExtensions", isDirectory: true)
            .appendingPathComponent(profile.uuidString, isDirectory: true)
    }

    private func defaults(_ name: String = "profile-move-\(UUID())") -> UserDefaults {
        suites.append(name)
        return UserDefaults(suiteName: name)!
    }

    private func install(_ items: [Installed]) throws {
        for item in items {
            let package = personal.appendingPathComponent(item.id, isDirectory: true)
            try FileManager.default.createDirectory(at: package, withIntermediateDirectories: true)
            try Data("{\"name\":\"\(item.name)\"}".utf8).write(to: package.appendingPathComponent("manifest.json"))
        }
        try JSONEncoder().encode(items).write(to: personal.appendingPathComponent("installed.json"))
    }

    private func item(_ id: String, enabled: Bool = true) -> Installed {
        Installed(id: id, name: id.uppercased(), version: "1", enabled: enabled, fromStore: true, permissions: [])
    }

    private func list(_ profile: UUID) -> [Installed]? {
        (try? Data(contentsOf: root(profile).appendingPathComponent("installed.json")))
            .flatMap { try? JSONDecoder().decode([Installed].self, from: $0) }
    }

    func testEachProfileGetsPersonalsListAndPackagesAsTheyWere() throws {
        try install([item("aaa"), item("bbb", enabled: false)])
        let work = UUID(), home = UUID()
        let settings = defaults()
        let own = [work: defaults(), home: defaults()]
        let copied = ProfileExtensionsMove.run(profiles: [work, home], from: personal, settings: settings,
                                               root: root, defaults: { own[$0] })
        XCTAssertEqual(Set(copied), [work, home])
        for profile in [work, home] {
            XCTAssertEqual(list(profile)?.map(\.id), ["aaa", "bbb"])
            XCTAssertEqual(list(profile)?.map(\.enabled), [true, false], "switched on and off as they were")
            XCTAssertTrue(FileManager.default.fileExists(atPath: root(profile).appendingPathComponent("aaa/manifest.json").path))
            XCTAssertTrue(FileManager.default.fileExists(atPath: root(profile).appendingPathComponent("bbb/manifest.json").path))
        }
        // Personal's own are where they were.
        XCTAssertTrue(FileManager.default.fileExists(atPath: personal.appendingPathComponent("aaa/manifest.json").path))
        XCTAssertNotNil(try? Data(contentsOf: personal.appendingPathComponent("installed.json")))
    }

    func testLunsChoicesGoAlongButNotWhatTheExtensionSetItself() throws {
        try install([item("aaa")])
        let settings = defaults(), mine = defaults()
        settings.set(true, forKey: "extensions.private.aaa")
        settings.set(["tabs"], forKey: "extensions.granted.aaa")
        settings.set(["permissions": ["scripting"]], forKey: "extensions.optional.aaa")
        settings.set(["aaa"], forKey: "extensions.pinnedOrder")
        SiteAccess(mode: .click, hosts: ["example.com"]).save("aaa", in: settings)
        settings.set(["privacy.services.passwordSavingEnabled": false], forKey: "extensions.settings.aaa")
        settings.set(true, forKey: "extensions.kept.aaa")
        let work = UUID()
        ProfileExtensionsMove.run(profiles: [work], from: personal, settings: settings, root: root, defaults: { _ in mine })
        XCTAssertTrue(mine.bool(forKey: "extensions.private.aaa"))
        XCTAssertEqual(mine.stringArray(forKey: "extensions.granted.aaa"), ["tabs"])
        XCTAssertEqual(mine.dictionary(forKey: "extensions.optional.aaa") as? [String: [String]], ["permissions": ["scripting"]])
        XCTAssertEqual(mine.stringArray(forKey: "extensions.pinnedOrder"), ["aaa"])
        XCTAssertEqual(SiteAccess.of("aaa", in: mine), SiteAccess(mode: .click, hosts: ["example.com"]))
        XCTAssertNil(mine.object(forKey: "extensions.settings.aaa"), "chrome.privacy and chrome.proxy are set again by the extension")
        XCTAssertNil(mine.object(forKey: "extensions.kept.aaa"))
    }

    func testAProfileWithAFolderOfItsOwnIsLeftAlone() throws {
        try install([item("aaa")])
        let work = UUID()
        try FileManager.default.createDirectory(at: root(work), withIntermediateDirectories: true)
        try JSONEncoder().encode([item("zzz")]).write(to: root(work).appendingPathComponent("installed.json"))
        let copied = ProfileExtensionsMove.run(profiles: [work], from: personal, settings: defaults(), root: root, defaults: { _ in nil })
        XCTAssertTrue(copied.isEmpty)
        XCTAssertEqual(list(work)?.map(\.id), ["zzz"])
    }

    func testRunTwiceCopiesOnce() throws {
        try install([item("aaa")])
        let work = UUID()
        let settings = defaults()
        XCTAssertEqual(ProfileExtensionsMove.run(profiles: [work], from: personal, settings: settings, root: root, defaults: { _ in nil }), [work])
        XCTAssertEqual(ProfileExtensionsMove.run(profiles: [work], from: personal, settings: settings, root: root, defaults: { _ in nil }), [])
        // No half copies left beside it.
        let beside = try FileManager.default.contentsOfDirectory(atPath: root(work).deletingLastPathComponent().path)
        XCTAssertEqual(beside, [work.uuidString])
    }

    func testNothingInstalledCopiesNothing() throws {
        let work = UUID()
        XCTAssertTrue(ProfileExtensionsMove.run(profiles: [work], from: personal, settings: defaults(), root: root, defaults: { _ in nil }).isEmpty)
        XCTAssertFalse(FileManager.default.fileExists(atPath: root(work).path), "a profile made later still starts empty")
    }

    func testAPackageMissingFromPersonalIsSkipped() throws {
        try install([item("aaa")])
        try JSONEncoder().encode([item("aaa"), item("gone")]).write(to: personal.appendingPathComponent("installed.json"))
        let work = UUID()
        ProfileExtensionsMove.run(profiles: [work], from: personal, settings: defaults(), root: root, defaults: { _ in nil })
        XCTAssertEqual(list(work)?.map(\.id), ["aaa", "gone"], "the list as Personal has it")
        XCTAssertFalse(FileManager.default.fileExists(atPath: root(work).appendingPathComponent("gone").path))
    }

    func testOnlyPersonalsNamesAreUnscoped() {
        TestWorld.enter()
        XCTAssertEqual(Extensions.shared.scoped("abc"), "abc")
        XCTAssertTrue(Extensions.separate)
    }
}
