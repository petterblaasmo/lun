import Darwin
import XCTest
@testable import Search

/// Where the agent socket goes (AgentSocketPlace): beside Lun's files when
/// the path fits a socket's address, in a short folder of its own when a
/// --user-data-dir is too deep for one, and listened on there all the same.
@MainActor
final class AgentSocketPlaceTests: XCTestCase {
    func testAUsualFolderKeepsItsSocketBesideIt() {
        let root = "/Users/someone/Library/Application Support/Lun"
        XCTAssertEqual(AgentSocketPlace.folder(for: root, temporary: "/var/folders/xx/T/"), root + "/Agent")
        XCTAssertEqual(AgentSocketPlace.socket(for: root, temporary: "/var/folders/xx/T/"), root + "/Agent/agent.sock")
    }

    func testADeepFolderGetsAShortPlaceOfItsOwn() {
        let deep = "/Users/someone/" + String(repeating: "a-long-folder-name/", count: 6) + "Lun"
        let other = deep + "-2"
        let temporary = "/var/folders/ab/abcdefghijklmnopqrstuvwxyz0000gn/T/"
        XCTAssertFalse(AgentSocketPlace.fits(deep + "/Agent/agent.sock"), "the test's folder is past the limit")
        let socket = AgentSocketPlace.socket(for: deep, temporary: temporary)
        XCTAssertTrue(socket.hasPrefix(temporary + "lun-agent-"))
        XCTAssertTrue(AgentSocketPlace.fits(socket))
        XCTAssertEqual(socket, AgentSocketPlace.socket(for: deep, temporary: temporary), "the same place every time")
        XCTAssertNotEqual(socket, AgentSocketPlace.socket(for: other, temporary: temporary), "one per folder")
    }

    func testTheShortPlaceIsListenedOnAndReached() throws {
        let files = FileManager.default
        let scratch = files.temporaryDirectory.appendingPathComponent("lsp-\(getpid())", isDirectory: true)
        let deep = scratch.appendingPathComponent(String(repeating: "a-long-folder-name/", count: 6) + "Lun").path
        try files.createDirectory(at: scratch, withIntermediateDirectories: true)
        defer { try? files.removeItem(at: scratch) }
        let socket = URL(fileURLWithPath: AgentSocketPlace.socket(for: deep, temporary: scratch.path))
        let fd = try XCTUnwrap(AgentControl.listen(at: socket), "a deep folder's socket is listened on")
        defer { close(fd) }

        var info = stat()
        XCTAssertEqual(lstat(socket.path, &info), 0)
        XCTAssertEqual(info.st_mode & S_IFMT, S_IFSOCK)
        XCTAssertEqual(info.st_mode & 0o777, 0o600)
        XCTAssertEqual(info.st_uid, getuid())
        XCTAssertEqual(lstat(socket.deletingLastPathComponent().path, &info), 0)
        XCTAssertEqual(info.st_mode & 0o777, 0o700, "a folder only this user can open")
        XCTAssertEqual(info.st_uid, getuid())

        let client = Darwin.socket(AF_UNIX, SOCK_STREAM, 0)
        defer { close(client) }
        var address = sockaddr_un()
        address.sun_family = sa_family_t(AF_UNIX)
        let bytes = Array(socket.path.utf8)
        withUnsafeMutableBytes(of: &address.sun_path) { $0.copyBytes(from: bytes) }
        let size = socklen_t(MemoryLayout<sockaddr_un>.size)
        let connected = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { Darwin.connect(client, $0, size) }
        }
        XCTAssertEqual(connected, 0, "an agent reaches it")
    }
}
