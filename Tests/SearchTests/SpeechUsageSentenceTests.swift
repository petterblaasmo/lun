import XCTest

/// #1568: without NSSpeechRecognitionUsageDescription in the app's
/// Info.plist, WebKit answers a page's webkitSpeechRecognition with
/// service-not-allowed before anyone is asked. Nothing in the app shows it
/// is missing, so the sentence build.sh writes is held here.
final class SpeechUsageSentenceTests: XCTestCase {
    func testTheAppSaysWhyPagesHearSpeech() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let build = try String(contentsOf: root.appendingPathComponent("build.sh"), encoding: .utf8)
        XCTAssertTrue(build.contains("<key>NSSpeechRecognitionUsageDescription</key>"))
        XCTAssertTrue(build.contains("<key>NSMicrophoneUsageDescription</key>"), "speech needs the microphone too")
    }
}
