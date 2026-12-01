import AppKit
import XCTest
@testable import Search

/// Every browser Lun brings things over from knows its app's bundle id, and
/// is shown by its app's icon wherever the app is, or by its letter when
/// only its data is on this Mac (ImportIcons.swift).
final class ImportIconsTests: XCTestCase {
    override class func setUp() {
        TestWorld.enter()
        super.setUp()
    }

    private static var every: [ImportSource] {
        Chromium.known.map(ImportSource.chromium) + Mozilla.known.map(ImportSource.mozilla)
            + WebKitBrowser.known.map(ImportSource.webkit)
    }

    func testEverySourceHasABundleIDOfItsOwn() {
        var seen: [String: String] = [:]
        for source in Self.every {
            XCTAssertFalse(source.bundleIDs.isEmpty, "\(source.name) has no bundle id")
            for id in source.bundleIDs {
                XCTAssertFalse(id.isEmpty, source.name)
                XCTAssertNil(seen[id], "\(id) is both \(seen[id] ?? "") and \(source.name)")
                seen[id] = source.name
            }
            XCTAssertFalse(source.appNames.isEmpty, "\(source.name) has no app name to look for")
        }
    }

    func testEverySourceResolvesToAnIcon() {
        for source in Self.every {
            switch source.icon {
            case .app(let image):
                XCTAssertGreaterThan(image.size.width, 0, source.name)
            case .letter(let letter):
                XCTAssertEqual(letter, String(source.name.prefix(1)).uppercased(), source.name)
            }
        }
    }

    /// The browsers on this Mac are shown by their own icons.
    func testAnInstalledAppIsShownByItsIcon() throws {
        let installed = Self.every.filter { source in
            source.bundleIDs.contains { NSWorkspace.shared.urlForApplication(withBundleIdentifier: $0) != nil }
        }
        try XCTSkipIf(installed.isEmpty, "no browser Lun imports from is on this Mac")
        for source in installed {
            guard case .app = source.icon else { return XCTFail("\(source.name) is installed and has no icon") }
        }
    }

    /// Found by its bundle id, whatever its file is called.
    func testAnAppIsFoundByItsBundleIDWhateverItsName() {
        let source = ImportSource.chromium(Chromium.Source(name: "Renamed \(UUID().uuidString)", folder: "", service: "", account: "",
                                                           app: "Not \(UUID().uuidString).app", bundleIDs: ["com.apple.Safari"]))
        XCTAssertNotNil(source.appURL, "Safari is on every Mac")
        guard case .app = source.icon else { return XCTFail("found by its bundle id, it wears its icon") }
    }

    /// Its data is here, its app isn't: its letter.
    func testAMissingAppFallsBackToItsLetter() {
        let source = ImportSource.mozilla(Mozilla.Source(name: "nowhere \(UUID().uuidString)", folders: [],
                                                         bundleIDs: ["no.such.app.\(UUID().uuidString)"],
                                                         apps: ["Nowhere \(UUID().uuidString).app"]))
        XCTAssertNil(source.appURL)
        guard case .letter(let letter) = source.icon else { return XCTFail("no app, so its letter") }
        XCTAssertEqual(letter, "N")
    }
}
