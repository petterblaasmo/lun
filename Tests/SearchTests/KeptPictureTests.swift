import AppKit
import WebKit
import XCTest
@testable import Search

/// A sleeping tab's picture is kept in a file, not in memory (KeptPicture):
/// the same bytes back, only its owner's to read, gone with the picture, at
/// launch and with what is cleared, and never written for a private tab.
@MainActor
final class KeptPictureTests: XCTestCase {
    private let jpeg = Data((0..<4096).map { UInt8($0 % 251) })
    private var browser: Browser!

    override class func setUp() {
        TestWorld.enter()
        super.setUp()
    }

    override func setUp() {
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.prohibited)
        browser = Browser(record: WindowRecord())
        KeptPicture.clear(now: true)
    }

    override func tearDown() {
        browser.closeAll()
        browser = nil
        KeptPicture.clear(now: true)
    }

    /// The pictures in the folder now, once what was asked for is done.
    private var written: [String] {
        KeptPicture.settle()
        return (try? FileManager.default.contentsOfDirectory(atPath: KeptPicture.folder.path)) ?? []
    }

    private func permissions(_ path: String) throws -> Int {
        try XCTUnwrap(FileManager.default.attributesOfItem(atPath: path)[.posixPermissions] as? Int)
    }

    func testItIsReadBackFromItsFile() throws {
        let kept = KeptPicture(jpeg, inMemory: false)
        XCTAssertEqual(kept.bytes, jpeg, "there from the start, written or not")
        XCTAssertEqual(written.count, 1)
        let path = try XCTUnwrap(kept.path)
        XCTAssertEqual(try Data(contentsOf: URL(fileURLWithPath: path)), jpeg)
        XCTAssertEqual(kept.bytes, jpeg)
    }

    func testOnlyItsOwnerMayReadIt() throws {
        // A folder that was there before, open to all.
        try FileManager.default.createDirectory(at: KeptPicture.folder, withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0o755])
        let kept = KeptPicture(jpeg, inMemory: false)
        XCTAssertEqual(written.count, 1)
        XCTAssertEqual(try permissions(KeptPicture.folder.path), 0o700)
        XCTAssertEqual(try permissions(XCTUnwrap(kept.path)), 0o600)
        XCTAssertEqual(try KeptPicture.folder.resourceValues(forKeys: [.isExcludedFromBackupKey]).isExcludedFromBackup, true)
    }

    func testTheFileGoesWithThePicture() {
        var kept: KeptPicture? = KeptPicture(jpeg, inMemory: false)
        XCTAssertEqual(written.count, 1)
        XCTAssertNotNil(kept)
        kept = nil
        XCTAssertEqual(written, [])
    }

    func testAPrivatePictureIsNeverWritten() {
        let kept = KeptPicture(jpeg, inMemory: true)
        XCTAssertEqual(written, [])
        XCTAssertNil(kept.path)
        XCTAssertEqual(kept.bytes, jpeg)
    }

    /// Here a file is where the folder would be.
    func testOneThatCantBeWrittenStaysInMemory() throws {
        try FileManager.default.createDirectory(at: KeptPicture.folder.deletingLastPathComponent(), withIntermediateDirectories: true)
        XCTAssertTrue(FileManager.default.createFile(atPath: KeptPicture.folder.path, contents: Data()))
        let kept = KeptPicture(jpeg, inMemory: false)
        KeptPicture.settle()
        XCTAssertNil(kept.path)
        XCTAssertEqual(kept.bytes, jpeg)
    }

    func testALaunchEmptiesTheFolder() throws {
        try FileManager.default.createDirectory(at: KeptPicture.folder, withIntermediateDirectories: true)
        try jpeg.write(to: KeptPicture.folder.appendingPathComponent("left-by-a-crash.jpg"))
        XCTAssertEqual(written.count, 1)
        KeptPicture.clearLeft()
        XCTAssertEqual(written, [])
        XCTAssertFalse(FileManager.default.fileExists(atPath: KeptPicture.folder.path))
    }

    /// The history, the cookies and the cache, each by itself.
    func testWhatIsClearedTakesThePicturesToo() {
        let clears: [(String, @MainActor (Browser) -> Void)] = [
            ("the cache", { $0.clearCache() }),
            ("the cookies", { $0.clearSites() }),
            ("the history", { $0.clearHistory() }),
            ("the last hour", { $0.clearHistory(range: .lastHour) }),
        ]
        for (what, clear) in clears {
            let kept = KeptPicture(jpeg, inMemory: false)
            let shy = KeptPicture(jpeg, inMemory: true)
            XCTAssertEqual(written.count, 1, what)
            clear(browser)
            XCTAssertEqual(written, [], what)
            XCTAssertNil(kept.bytes, what)
            XCTAssertEqual(shy.bytes, jpeg, "\(what): in memory, and goes with its private tab")
        }
    }

    // MARK: - a tab's

    private func sleeping(shy: Bool = false) throws -> Tab {
        let tab = Tab(shy: shy, configuration: Web.configuration(shy: shy, space: browser.spaceID))
        tab.setAddressOptimistically(try XCTUnwrap(URL(string: "http://127.0.0.1:9/kept")))
        browser.prepare(tab)
        browser.insert(tab, at: browser.tabs.count)
        _ = tab.web
        tab.sleep(picture: jpeg)
        XCTAssertTrue(tab.asleep)
        XCTAssertTrue(tab.hasKeptPicture)
        XCTAssertEqual(tab.keptPicture, jpeg)
        return tab
    }

    func testASleepingTabsPictureIsGoneOnceItWakes() throws {
        let tab = try sleeping()
        XCTAssertEqual(written.count, 1)
        XCTAssertEqual(tab.keptPicture, jpeg, "from its file by now")
        tab.wake()
        XCTAssertFalse(tab.hasKeptPicture)
        XCTAssertEqual(written, [])
    }

    func testASleepingTabsPictureIsGoneOnceItCloses() throws {
        let tab = try sleeping()
        XCTAssertEqual(written.count, 1)
        browser.close(tab)
        XCTAssertEqual(written, [], "though something still holds the tab")
        withExtendedLifetime(tab) {}
    }

    func testAPrivateTabsPictureStaysInMemory() throws {
        let tab = try sleeping(shy: true)
        XCTAssertEqual(written, [])
        XCTAssertEqual(tab.keptPicture, jpeg)
    }

    /// Cleared while it sleeps, the tab wakes all the same.
    func testATabWakesWithoutAClearedPicture() throws {
        let tab = try sleeping()
        XCTAssertEqual(written.count, 1)
        browser.clearCache()
        KeptPicture.settle()
        XCTAssertNil(tab.keptPicture)
        XCTAssertTrue(tab.wake())
        XCTAssertNil(tab.cover)
        XCTAssertFalse(tab.asleep)
    }
}
