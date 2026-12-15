import XCTest
@testable import Search

/// A dev build is an app of its own, never a copy of the real Lun: its own
/// identifier and no claim on links (build.sh), and a world of its own
/// however it is opened (Store.devBuild). Under Lun's own identifier, 278
/// copies built on one Mac were each the browser to macOS, and a link
/// clicked in Mail went to whichever was running.
final class DevBuildApartTests: XCTestCase {
    private let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        .deletingLastPathComponent()

    func testADevBuildOpenedByHandIsInItsOwnWorld() {
        XCTAssertEqual(Store.world(asked: nil, dev: true), "dev", "a double-click in the Finder")
        XCTAssertEqual(Store.world(asked: "try-049", dev: true), "try-049", "a world named for it")
        XCTAssertEqual(Store.world(asked: "", dev: true), "test")
        XCTAssertEqual(Store.world(asked: "1", dev: true), "test")
    }

    func testAnyOtherTestRunIsWhereItWas() {
        XCTAssertEqual(Store.world(asked: nil, dev: false), "test", "run from the build folder")
        XCTAssertEqual(Store.world(asked: "1", dev: false), "test")
        XCTAssertEqual(Store.world(asked: "Test", dev: false), "test")
        XCTAssertEqual(Store.world(asked: "Split Tests-1a2b", dev: false), "splittests-1a2b")
    }

    func testADevBuildsWorldsKeepStoresOfTheirOwn() {
        // All its worlds share one WebKit container, as they did under
        // Lun's own identifier: WebKit's default store would be every
        // world's.
        XCTAssertFalse(Store.ownContainer(Store.ownIdentifier))
        XCTAssertFalse(Store.ownContainer(Store.devIdentifier))
        XCTAssertTrue(Store.ownContainer("com.lunbrowser.lun.textcheck"), "a probe's copy under an identifier of its own")
        XCTAssertTrue(Store.ownContainer(nil))
        XCTAssertNotEqual(Store.devIdentifier, Store.ownIdentifier)
    }

    func testOnlyWhatGoesInADiskImageHasLunsOwnIdentifier() throws {
        let build = try String(contentsOf: root.appendingPathComponent("build.sh"), encoding: .utf8)
        XCTAssertTrue(build.contains(#""") [ "$STEP" = "app" ] && DEV=1 || DEV=0 ;;"#), "a plain build is a dev build")
        XCTAssertTrue(build.contains(#"[ "$DEV" = 1 ] && APPID="\#(Store.devIdentifier)""#))
        XCTAssertTrue(build.contains("<key>CFBundleIdentifier</key><string>$APPID</string>"))
        XCTAssertFalse(build.contains("<key>CFBundleIdentifier</key><string>\(Store.ownIdentifier)</string>"))
        // No scheme, no kind of file, no type of its own, no Handoff.
        XCTAssertTrue(build.contains("for KEY in CFBundleURLTypes CFBundleDocumentTypes UTExportedTypeDeclarations NSUserActivityTypes; do"))
        // The profile is for Lun's own identifier: signed with it, a dev
        // build would not open.
        XCTAssertTrue(build.contains(#"if [ "$DEV" != 1 ] && [ -f "Search.provisionprofile" ]; then"#))
    }

    func testTheScriptsThatOpenTheAppRefuseACopyOfTheRealOne() throws {
        for script in ["Tests/split_view.py", "Tests/blocker_bench.py", "Tests/bench_mcp.py", "Tests/autocorrect.py",
                       "Tests/text_replacement.py", "Tests/extension_copies.py", "bench-mcp"] {
            let text = try String(contentsOf: root.appendingPathComponent(script), encoding: .utf8)
            XCTAssertTrue(text.contains("copy_apart.check("), script)
        }
        let fresh = try String(contentsOf: root.appendingPathComponent("fresh.sh"), encoding: .utf8)
        XCTAssertTrue(fresh.contains(#"if [ "$IDENT" = "com.lunbrowser.lun" ]; then"#))
        // Every probe opens the app through one of those two modules.
        let tests = root.appendingPathComponent("Tests")
        for file in try FileManager.default.contentsOfDirectory(atPath: tests.path) where file.hasSuffix(".py") {
            let text = try String(contentsOf: tests.appendingPathComponent(file), encoding: .utf8)
            guard text.contains("Lun.app"), file != "copy_apart.py" else { continue }
            XCTAssertTrue(text.contains("split_view") || text.contains("blocker_bench") || text.contains("copy_apart"), file)
        }
    }
}
