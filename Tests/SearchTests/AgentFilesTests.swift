import XCTest
@testable import Search

/// A coding agent's folder for files (AgentFiles): which folders can be
/// given, what a page's name for a download becomes, and which files attach
/// may hand a page. And that the folder is the agent's only with Allow.
@MainActor
final class AgentFilesTests: XCTestCase {
    private var scratch: URL!

    override class func setUp() {
        TestWorld.enter()
        super.setUp()
    }

    override func setUpWithError() throws {
        scratch = FileManager.default.temporaryDirectory.appendingPathComponent("agent-files-\(UUID().uuidString)")
            .resolvingSymlinksInPath()
        try FileManager.default.createDirectory(at: scratch, withIntermediateDirectories: true)
    }

    override func tearDown() async throws {
        AgentControl.shared.showForTest(nil)
        try? FileManager.default.removeItem(at: scratch)
        try await super.tearDown()
    }

    func testOnlyAFolderThatHoldsNothingOfLunsOrTheMacs() {
        let home = URL(fileURLWithPath: "/Users/someone")
        let data = home.appendingPathComponent("Library/Application Support/Lun")
        func refused(_ path: String) -> Bool { AgentFiles.refusal(URL(fileURLWithPath: path), home: home, data: data) != nil }
        XCTAssertFalse(refused("/Users/someone/Downloads"))
        XCTAssertFalse(refused("/Users/someone/Downloads/Invoices"))
        XCTAssertFalse(refused("/Volumes/Drive/Agent"))
        XCTAssertTrue(refused("/Users/someone"), "the whole home folder")
        XCTAssertTrue(refused("/Users"), "above home")
        XCTAssertTrue(refused("/"), "the disk")
        XCTAssertTrue(refused("/Volumes/Drive"), "a whole drive")
        XCTAssertTrue(refused("/tmp/x"), "outside home")
        XCTAssertTrue(refused("/Users/someone/Library"), "Library")
        XCTAssertTrue(refused("/Users/someone/Library/Mobile Documents"), "inside Library")
        XCTAssertTrue(refused("/Users/someone/.ssh"), "hidden")
        XCTAssertTrue(refused("/Users/someone/code/.git"), "hidden below")
        XCTAssertTrue(refused("/Users/someone/../someone/.ssh"), "said another way")
        let lun = URL(fileURLWithPath: "/Users/someone/Lun data")
        XCTAssertNotNil(AgentFiles.refusal(lun, home: home, data: lun), "Lun's own folder")
        XCTAssertNotNil(AgentFiles.refusal(lun.deletingLastPathComponent().appendingPathComponent("Lun data/x"), home: home, data: lun))
    }

    func testADownloadsNameStaysInTheFolder() {
        XCTAssertEqual(AgentFiles.name("invoice.pdf"), "invoice.pdf")
        XCTAssertEqual(AgentFiles.name("../../etc/passwd"), "passwd")
        XCTAssertEqual(AgentFiles.name(".zshrc"), "zshrc")
        XCTAssertEqual(AgentFiles.name("a:b.txt"), "a-b.txt")
        XCTAssertEqual(AgentFiles.name(""), "download")
        XCTAssertEqual(AgentFiles.name(nil), "download")
        XCTAssertEqual(AgentFiles.name(".."), "download")
    }

    func testAttachTakesOnlyPlainFilesInTheFolder() throws {
        let manager = FileManager.default
        try Data("a".utf8).write(to: scratch.appendingPathComponent("logo.png"))
        try Data("b".utf8).write(to: scratch.appendingPathComponent(".secret"))
        try manager.createDirectory(at: scratch.appendingPathComponent("sub"), withIntermediateDirectories: true)
        try Data("c".utf8).write(to: scratch.appendingPathComponent("sub/inner.txt"))
        let outside = scratch.deletingLastPathComponent().appendingPathComponent("outside-\(UUID().uuidString).txt")
        try Data("d".utf8).write(to: outside)
        defer { try? manager.removeItem(at: outside) }
        try manager.createSymbolicLink(at: scratch.appendingPathComponent("link.txt"), withDestinationURL: outside)

        XCTAssertEqual(try AgentFiles.pick(["logo.png"], in: scratch).map(\.lastPathComponent), ["logo.png"])
        for names in [["sub/inner.txt"], ["../" + outside.lastPathComponent], [".secret"], ["link.txt"], ["sub"],
                      ["nothing.png"], [], Array(repeating: "logo.png", count: AgentFiles.attachMost + 1)] {
            XCTAssertThrowsError(try AgentFiles.pick(names, in: scratch), "\(names)")
        }
        XCTAssertEqual(AgentFiles.list(scratch).compactMap { $0["name"] as? String }, ["logo.png"])
    }

    /// Picked in the question, it is the agent's only once you press Allow;
    /// a folder refused is never kept, and attach holds nothing unasked.
    func testTheFolderIsGivenOnlyWithAllow() throws {
        let agents = AgentControl.shared
        let browser = Browser(record: WindowRecord())
        defer { browser.closeAll() }
        let home = scratch!
        let folder = home.appendingPathComponent("Agent")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)

        agents.showForTest("Claude Code", in: browser, asking: true)
        agents.folderForTest(home, home: home)
        XCTAssertNil(agents.asking?.wantsFolder, "the home folder itself")
        XCTAssertNotNil(agents.asking?.folderRefused)
        agents.folderForTest(folder, home: home)
        XCTAssertEqual(agents.asking?.wantsFolder, folder.resolvingSymlinksInPath())
        XCTAssertNil(agents.asking?.folder, "nothing before Allow")
        let session = try XCTUnwrap(agents.asking)
        agents.answerForTest(allow: true, seesTabs: false)
        XCTAssertEqual(session.folder, folder.resolvingSymlinksInPath())
        let tab = try XCTUnwrap(browser.tabs.last)
        XCTAssertNil(agents.filesForChooser(in: tab, multiple: true), "no chooser answered unasked")
        XCTAssertFalse(agents.savesDownloads(in: tab), "not a tab of its own")

        agents.showForTest("Claude Code", in: browser, asking: true)
        agents.folderForTest(folder, home: home)
        let refused = try XCTUnwrap(agents.asking)
        agents.answerForTest(allow: false, seesTabs: false)
        XCTAssertNil(refused.folder, "Don't Allow gives nothing")
    }
}
