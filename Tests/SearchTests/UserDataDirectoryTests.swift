import XCTest
@testable import Search

/// --user-data-dir (UserDataDirectory.swift, Store): which folder is asked
/// for, what is refused, and how each folder's WebKit stores and settings
/// are kept apart from every other's.
final class UserDataDirectoryTests: XCTestCase {
    private let launch = URL(fileURLWithPath: "/tmp/launch", isDirectory: true)

    func testNoFolderAskedLeavesTheUsualOne() throws {
        XCTAssertNil(try UserDataDirectory.parse(["Lun"], workingDirectory: launch))
        XCTAssertNil(try UserDataDirectory.parse(["Lun", "--profile", "Work"], workingDirectory: launch))
        // The unit tests are given none: their world is the usual one.
        XCTAssertNil(Store.userDataDirectory)
    }

    func testRelativeFolderIsFromWhereLunWasStarted() throws {
        let root = try XCTUnwrap(UserDataDirectory.parse(["Lun", "--user-data-dir", "data/../browser"], workingDirectory: launch))
        XCTAssertEqual(root.path, "/tmp/launch/browser")
        let equals = try XCTUnwrap(UserDataDirectory.parse(["Lun", "--user-data-dir=browser"], workingDirectory: launch))
        XCTAssertEqual(equals.path, "/tmp/launch/browser")
    }

    func testAbsoluteAndHomeFoldersAreKept() throws {
        let root = try XCTUnwrap(UserDataDirectory.parse(["Lun", "--user-data-dir", "/var/tmp/b"], workingDirectory: launch))
        XCTAssertEqual(root.path, "/var/tmp/b")
        let home = try XCTUnwrap(UserDataDirectory.parse(["Lun", "--user-data-dir", "~/b"], workingDirectory: launch))
        XCTAssertEqual(home.path, (("~/b") as NSString).expandingTildeInPath)
    }

    func testMissingEmptyAndRepeatedFoldersAreRefused() {
        let cases: [([String], UserDataDirectory.ArgumentError)] = [
            (["Lun", "--user-data-dir"], .missingPath),
            (["Lun", "--user-data-dir", "--profile", "Work"], .missingPath),
            (["Lun", "--user-data-dir", ""], .emptyPath),
            (["Lun", "--user-data-dir="], .emptyPath),
            (["Lun", "--user-data-dir", "a", "--user-data-dir=b"], .repeated),
        ]
        for (arguments, expected) in cases {
            XCTAssertThrowsError(try UserDataDirectory.parse(arguments, workingDirectory: launch), "\(arguments)") {
                XCTAssertEqual($0 as? UserDataDirectory.ArgumentError, expected, "\(arguments)")
            }
        }
    }

    func testPrepareMakesTheFolderAndRefusesAFile() throws {
        let parent = FileManager.default.temporaryDirectory.appendingPathComponent("lun-data-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: parent) }
        let nested = parent.appendingPathComponent("one/two", isDirectory: true)
        let made = try UserDataDirectory.prepare(nested)
        var isDirectory: ObjCBool = false
        XCTAssertTrue(FileManager.default.fileExists(atPath: made.path, isDirectory: &isDirectory))
        XCTAssertTrue(isDirectory.boolValue)
        XCTAssertEqual(try UserDataDirectory.prepare(nested), made, "a folder already there is taken as it is")

        let file = parent.appendingPathComponent("file")
        try Data("x".utf8).write(to: file)
        XCTAssertThrowsError(try UserDataDirectory.prepare(file)) {
            XCTAssertEqual($0 as? UserDataDirectory.ArgumentError, .notDirectory(file.path))
        }
    }

    func testEachFolderHasWebKitStoresOfItsOwn() {
        let space = UUID(uuidString: "00000000-0000-0000-0000-000000000123")!
        let one = URL(fileURLWithPath: "/tmp/one"), two = URL(fileURLWithPath: "/tmp/two")
        // The usual folder keeps the identifiers it always had.
        XCTAssertEqual(Store.webKitID(space, root: nil), space)
        XCTAssertEqual(Store.webKitID(space), space)
        // Another folder: the same each launch, and no other folder's.
        XCTAssertEqual(Store.webKitID(space, root: one), Store.webKitID(space, root: one))
        XCTAssertNotEqual(Store.webKitID(space, root: one), space)
        XCTAssertNotEqual(Store.webKitID(space, root: one), Store.webKitID(space, root: two))
        XCTAssertNotEqual(Store.webKitID(Store.probeStore(1), root: one), Store.webKitID(Store.probeStore(2), root: one))
    }

    func testEachFolderHasSettingsOfItsOwn() {
        let one = URL(fileURLWithPath: "/tmp/one"), two = URL(fileURLWithPath: "/tmp/two")
        XCTAssertEqual(Store.settingsSuite(for: one), Store.settingsSuite(for: one))
        XCTAssertNotEqual(Store.settingsSuite(for: one), Store.settingsSuite(for: two))
        XCTAssertTrue(Store.settingsSuite(for: one).hasPrefix("com.lunbrowser.lun.data."))
    }
}
