import XCTest
@testable import Search

/// The README says how often Lun looks for a newer Lun. Settings and the
/// website went on saying "every hour" for weeks after the code went to a
/// quarter of one, so the README is held to `Updater.beat` here.
final class UpdatePaceTests: XCTestCase {
    func testTheReadmeSaysHowOftenLunLooksForANewerLun() throws {
        let readme = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("README.md")
        let lines = try String(contentsOf: readme, encoding: .utf8).split(separator: "\n")
        let row = try XCTUnwrap(lines.first { $0.hasPrefix("| A newer Lun |") },
                                "README.md, Where your data is: the row that says when Lun looks for a newer Lun")
        let said = row.matches(of: #/every (\d+ )?(minute|hour|day)s?/#).map { String($0.output.0) }
        XCTAssertEqual(said, [Updater.pace], "README.md against Updater.beat")
    }
}
