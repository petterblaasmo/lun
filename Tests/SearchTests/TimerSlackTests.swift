import XCTest
@testable import Search

/// A timer that repeats for as long as Lun is open, or an agent or an app is
/// connected, has slack (`tolerance`), so macOS can wake the processor once
/// for several of them rather than on each one's exact beat. The ones left
/// exact are named here with why.
final class TimerSlackTests: XCTestCase {
    func testATimerThatRunsForLongHasSlack() throws {
        let exact: [String: (timers: Int, why: String)] = [
            "Bench.swift": (3, "measures frames, in a test run"),
            "Bookmarks.swift": (1, "until the button of a drag comes up"),
            "BookmarksBar.swift": (1, "until the button of a drag comes up"),
            "BookmarksPage.swift": (1, "until the button of a drag comes up"),
            "ExtensionPopup.swift": (1, "sizes an open popup as its page changes"),
            "Float.swift": (3, "draws the floating video's bar, its glide and its landing"),
            "SiteCard.swift": (1, "keeps the card under a field that moves"),
            "SpaceSwipe.swift": (1, "draws a slide the display stopped drawing"),
            "WheelGlide.swift": (1, "draws a scroll"),
        ]
        let sources = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("Sources/Search", isDirectory: true)
        var repeating = 0
        for file in try FileManager.default.contentsOfDirectory(at: sources, includingPropertiesForKeys: nil)
        where file.pathExtension == "swift" {
            let lines = try String(contentsOf: file, encoding: .utf8).components(separatedBy: "\n")
                .filter { !$0.trimmingCharacters(in: .whitespaces).hasPrefix("//") }
            let timers = lines.filter { $0.contains("Timer") && $0.contains("repeats: true") }.count
            let slack = lines.filter { $0.contains(".tolerance = ") }.count
            repeating += timers
            let name = file.lastPathComponent
            XCTAssertLessThanOrEqual(timers - slack, exact[name]?.timers ?? 0,
                                     "\(name): give the repeating timer a tolerance, about a tenth, or name it here with why")
        }
        XCTAssertGreaterThan(repeating, 15)
    }
}
