import XCTest

/// No test opens a settings suite of its own: `MemoryDefaults()` instead,
/// where the reasons are. The test classes' own sources are read for it.
final class SettingsSuitesTests: XCTestCase {
    /// How many each file may open, and why. One that is taken out of a file
    /// comes off here too.
    private static let allowed: [String: (Int, String)] = [
        "MemoryDefaultsTests.swift": (1, "the real suite it is compared with, in the run's own folder"),
        "SyncDefaultTests.swift": (1, "one for the run, in its own folder: MemoryDefaults() once #1885, which changes the lines round it, is in"),
        "IPhoneAskTests.swift": (1, "skipped in Lun, and gone with #1834"),
        "OptInTests.swift": (2, "skipped in Lun, and gone with #1834; one comes with #1852"),
        "VaultAndUpdaterTests.swift": (1, "one name, only read, and gone with #1834"),
        "WhatsNewTests.swift": (1, "left for a release to change: the release notes' files are its own"),
        // Written before this was here, in pull requests still open on
        // 28 Dec 2026: to be MemoryDefaults() once they are in.
        "AsChromeTests.swift": (1, "#1858"),
        "BetaFeedTests.swift": (1, "#1871"),
        "BookmarkKeyTests.swift": (1, "#1921"),
        "CaptivePortalTests.swift": (1, "#1852"),
        "DefaultForAWeekTests.swift": (1, "#1847"),
        "DownloadFlightTests.swift": (1, "#1866"),
        "DuskOfferTests.swift": (1, "#1916"),
        "ExtensionOptionalGrantsTests.swift": (1, "#1821"),
        "FirstWeekTests.swift": (1, "#1916"),
        "FolderSyncGoneTests.swift": (1, "#1886"),
        "RetiredSettingsTests.swift": (1, "#1912"),
    ]

    func testNoTestOpensASettingsSuiteOfItsOwn() throws {
        let folder = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
        let files = try XCTUnwrap(FileManager.default.enumerator(at: folder, includingPropertiesForKeys: nil))
            .compactMap { $0 as? URL }.filter { $0.pathExtension == "swift" }
        XCTAssertGreaterThan(files.count, 100, "the test classes are read from \(folder.path)")
        // Put together here, so this file doesn't find itself.
        let opening = "UserDefaults(" + "suiteName:"
        for file in files {
            let opened = try String(contentsOf: file, encoding: .utf8).split(separator: "\n")
                .filter { $0.contains(opening) && !$0.drop(while: \.isWhitespace).hasPrefix("//") }.count
            let most = Self.allowed[file.lastPathComponent]?.0 ?? 0
            XCTAssertLessThanOrEqual(opened, most, """
                \(file.lastPathComponent) opens a settings suite. Use MemoryDefaults() or, where the name matters, \
                MemoryDefaults.named(_:): a suite's file comes back after the test, and each one takes a place \
                in macOS's settings service, which has 512 for every app on the Mac.
                """)
        }
    }
}
