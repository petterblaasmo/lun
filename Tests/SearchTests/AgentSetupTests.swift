import XCTest
@testable import Search

/// The lines Settings offers to connect an agent (AgentSetup): this copy's
/// own helper in each, written so a shell and a JSON file take it whole.
final class AgentSetupTests: XCTestCase {
    func testTheHelperIsInsideTheAppOrBesideTheBinary() {
        let app = URL(fileURLWithPath: "/Applications/Lun.app")
        XCTAssertEqual(AgentSetup.helper(bundle: app, executable: app.appendingPathComponent("Contents/MacOS/Lun")).path,
                       "/Applications/Lun.app/Contents/Helpers/lun")
        let built = URL(fileURLWithPath: "/repo/.build/debug/Search")
        XCTAssertEqual(AgentSetup.helper(bundle: URL(fileURLWithPath: "/repo/.build/debug"), executable: built).path,
                       "/repo/.build/debug/lun")
    }

    func testEachClientGetsTheExactLine() {
        let clients = AgentSetup.clients(helper: "/Applications/Lun.app/Contents/Helpers/lun")
        XCTAssertEqual(clients.map(\.id), ["claude", "codex", "other"])
        XCTAssertEqual(clients[0].text, "claude mcp add lun -- /Applications/Lun.app/Contents/Helpers/lun mcp")
        XCTAssertEqual(clients[1].text, "codex mcp add lun -- /Applications/Lun.app/Contents/Helpers/lun mcp")
        XCTAssertEqual(clients[2].text, #""lun": {"command": "/Applications/Lun.app/Contents/Helpers/lun", "args": ["mcp"]}"#)
        // The JSON line is an entry a client's list of servers takes as it is.
        let entry = try? JSONSerialization.jsonObject(with: Data(("{" + clients[2].text + "}").utf8)) as? [String: [String: Any]]
        XCTAssertEqual(entry?["lun"]?["command"] as? String, "/Applications/Lun.app/Contents/Helpers/lun")
        XCTAssertEqual(entry?["lun"]?["args"] as? [String], ["mcp"])
    }

    func testAnAwkwardPathIsQuotedForTheShellAndEscapedForJSON() {
        let path = "/Users/x/My Apps/Lun's \"copy\".app/Contents/Helpers/lun"
        XCTAssertEqual(AgentSetup.quoted(path), #"'/Users/x/My Apps/Lun'\''s "copy".app/Contents/Helpers/lun'"#)
        XCTAssertEqual(AgentSetup.quoted(""), "''")
        let said = AgentSetup.clients(helper: path)[2].text
        let entry = try? JSONSerialization.jsonObject(with: Data(("{" + said + "}").utf8)) as? [String: [String: Any]]
        XCTAssertEqual(entry?["lun"]?["command"] as? String, path)
    }
}
