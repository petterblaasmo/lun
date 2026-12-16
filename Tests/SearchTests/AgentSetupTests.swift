import AppKit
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
        XCTAssertEqual(clients[0].text, "claude plugin marketplace add petterblaasmo/lun && claude plugin install lun@lun")
        XCTAssertEqual(clients[1].text, "codex mcp add lun -- /Applications/Lun.app/Contents/Helpers/lun mcp")
        XCTAssertEqual(clients[2].text, #""lun": {"command": "/Applications/Lun.app/Contents/Helpers/lun", "args": ["mcp"]}"#)
        // The JSON line is an entry a client's list of servers takes as it is.
        let entry = try? JSONSerialization.jsonObject(with: Data(("{" + clients[2].text + "}").utf8)) as? [String: [String: Any]]
        XCTAssertEqual(entry?["lun"]?["command"] as? String, "/Applications/Lun.app/Contents/Helpers/lun")
        XCTAssertEqual(entry?["lun"]?["args"] as? [String], ["mcp"])
    }

    /// A copy the plugin wouldn't look for first gets its own path, in
    /// every project: `claude mcp add` alone adds to one project only.
    func testACopyElsewhereGetsItsOwnPathInEveryProject() {
        let claude = AgentSetup.clients(helper: "/Users/x/Builds/Lun.app/Contents/Helpers/lun")[0]
        XCTAssertEqual(claude.text, "claude mcp add --scope user lun -- /Users/x/Builds/Lun.app/Contents/Helpers/lun mcp")
        let home = AgentSetup.clients(helper: NSHomeDirectory() + "/Applications/Lun.app/Contents/Helpers/lun")[0]
        XCTAssertEqual(home.text, AgentSetup.pluginLine)
    }

    /// Each app once, in one list: the lines to copy, the apps that add
    /// Lun themselves where installed, and the line for any other app last,
    /// which names none of those.
    func testEachAppIsOfferedOnce() {
        let path = "/Applications/Lun.app/Contents/Helpers/lun"
        XCTAssertEqual(AgentSetup.ways(helper: path, installed: { _ in false }).map(\.id), ["claude", "codex", "other"])
        XCTAssertEqual(AgentSetup.ways(helper: path, installed: { $0.id != "cursor" }).map(\.id),
                       ["claude", "codex", "claude-desktop", "vscode", "other"])
        let other = AgentSetup.clients(helper: path).first { $0.id == "other" }?.more ?? ""
        for named in AgentSetup.installers.map(\.name) + ["Claude Code", "Codex"] {
            XCTAssertFalse(other.contains(named), named)
        }
    }

    func testAnAwkwardPathIsQuotedForTheShellAndEscapedForJSON() {
        let path = "/Users/x/My Apps/Lun's \"copy\".app/Contents/Helpers/lun"
        XCTAssertEqual(AgentSetup.quoted(path), #"'/Users/x/My Apps/Lun'\''s "copy".app/Contents/Helpers/lun'"#)
        XCTAssertEqual(AgentSetup.quoted(""), "''")
        let said = AgentSetup.clients(helper: path)[2].text
        let entry = try? JSONSerialization.jsonObject(with: Data(("{" + said + "}").utf8)) as? [String: [String: Any]]
        XCTAssertEqual(entry?["lun"]?["command"] as? String, path)
    }

    func testCursorsInstallLinkCarriesTheServerInBase64() throws {
        let link = try XCTUnwrap(AgentSetup.cursorLink(helper: "/Applications/Lun.app/Contents/Helpers/lun"))
        XCTAssertEqual(link.scheme, "cursor")
        let items = URLComponents(url: link, resolvingAgainstBaseURL: false)?.queryItems ?? []
        XCTAssertEqual(items.first { $0.name == "name" }?.value, "lun")
        let config = try XCTUnwrap(items.first { $0.name == "config" }?.value.flatMap { Data(base64Encoded: $0) })
        let server = try XCTUnwrap(JSONSerialization.jsonObject(with: config) as? [String: Any])
        XCTAssertEqual(server["command"] as? String, "/Applications/Lun.app/Contents/Helpers/lun")
        XCTAssertEqual(server["args"] as? [String], ["mcp"])
    }

    func testVSCodesInstallLinkCarriesTheServerAsJSON() throws {
        let path = "/Users/x/My Apps/Lun.app/Contents/Helpers/lun"
        let link = try XCTUnwrap(AgentSetup.vscodeLink(helper: path))
        XCTAssertTrue(link.absoluteString.hasPrefix("vscode:mcp/install?%7B"), link.absoluteString)
        let json = try XCTUnwrap(link.absoluteString.dropFirst("vscode:mcp/install?".count).removingPercentEncoding)
        let server = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any])
        XCTAssertEqual(server["name"] as? String, "lun")
        XCTAssertEqual(server["type"] as? String, "stdio")
        XCTAssertEqual(server["command"] as? String, path)
        XCTAssertEqual(AgentSetup.component("a b/c?d&e+f"), "a%20b%2Fc%3Fd%26e%2Bf", "as encodeURIComponent")
    }

    func testClaudeDesktopsBundleHandsOverToTheHelper() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("lun-mcpb-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let icon = try XCTUnwrap(AgentSetup.appIcon(), "an icon, if only the generic app's")
        let made = try AgentSetup.bundle(helper: "/Users/x/Lun's apps/Lun.app/Contents/Helpers/lun", version: "0.1.10", icon: icon, in: folder)
        XCTAssertEqual(made.pathExtension, "mcpb")
        // Kept where asked, for the official mcpb tool to check.
        if let keep = ProcessInfo.processInfo.environment["LUN_KEEP_MCPB"] {
            try? FileManager.default.removeItem(atPath: keep)
            try FileManager.default.copyItem(at: made, to: URL(fileURLWithPath: keep))
        }
        let out = folder.appendingPathComponent("open")
        let unzip = Process()
        unzip.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
        unzip.arguments = ["-x", "-k", made.path, out.path]
        try unzip.run()
        unzip.waitUntilExit()
        let manifest = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: out.appendingPathComponent("manifest.json"))) as? [String: Any])
        XCTAssertEqual(manifest["manifest_version"] as? String, "0.3")
        XCTAssertEqual(manifest["version"] as? String, "0.1.10")
        XCTAssertEqual(manifest["icon"] as? String, "icon.png")
        let png = try Data(contentsOf: out.appendingPathComponent("icon.png"))
        XCTAssertEqual(NSBitmapImageRep(data: png)?.pixelsWide, 512)
        let server = try XCTUnwrap(manifest["server"] as? [String: Any])
        XCTAssertEqual(server["type"] as? String, "binary")
        XCTAssertEqual(server["entry_point"] as? String, "server/lun")
        XCTAssertEqual((server["mcp_config"] as? [String: Any])?["command"] as? String, "${__dirname}/server/lun")
        let script = out.appendingPathComponent("server/lun")
        XCTAssertTrue(FileManager.default.isExecutableFile(atPath: script.path), "the entry point stays executable in the zip")
        XCTAssertEqual(try String(contentsOf: script, encoding: .utf8),
                       "#!/bin/sh\nexec '/Users/x/Lun'\\''s apps/Lun.app/Contents/Helpers/lun' \"$@\"\n")
    }
}

/// What Lun runs itself after developer tools are first downloaded
/// (AgentAutoSetup): Settings' own lines, for the agents that lack Lun.
@MainActor
final class AgentAutoSetupTests: XCTestCase {
    private let path = "/Applications/Lun.app/Contents/Helpers/lun"

    func testRunsSettingsLineForEachAgentWithoutLun() {
        let claude = AgentAutoSetup.Found(id: "claude", name: "Claude Code", has: false)
        let codex = AgentAutoSetup.Found(id: "codex", name: "Codex", has: false)
        XCTAssertEqual(AgentAutoSetup.line(for: claude, helper: path), AgentSetup.pluginLine)
        XCTAssertEqual(AgentAutoSetup.line(for: codex, helper: path), "codex mcp add lun -- \(path) mcp")
    }

    func testLeavesAnAgentThatHasLun() {
        XCTAssertNil(AgentAutoSetup.line(for: .init(id: "claude", name: "Claude Code", has: true), helper: path))
        XCTAssertNil(AgentAutoSetup.line(for: .init(id: "codex", name: "Codex", has: true), helper: path))
    }

    func testSkipsAMarketplaceAddedAlready() {
        let claude = AgentAutoSetup.Found(id: "claude", name: "Claude Code", has: false, marketplace: true)
        XCTAssertEqual(AgentAutoSetup.line(for: claude, helper: path), AgentSetup.pluginInstallLine)
        // A copy elsewhere adds its own path; no marketplace in that line.
        let elsewhere = "/Users/x/Builds/Lun.app/Contents/Helpers/lun"
        XCTAssertEqual(AgentAutoSetup.line(for: claude, helper: elsewhere), "claude mcp add --scope user lun -- \(elsewhere) mcp")
    }

    func testReadsThePluginListAfterAnyLeadingLine() {
        let json = "Checking…\n[{\"id\": \"lun@lun\"}, {\"id\": \"cure@cure\"}]"
        XCTAssertEqual(AgentAutoSetup.ids(json, key: "id"), ["lun@lun", "cure@cure"])
        XCTAssertEqual(AgentAutoSetup.ids("not json", key: "id"), [])
    }

    func testFindsLunInCodexConfig() {
        XCTAssertTrue(AgentAutoSetup.codexHasLun(toml: "model = \"x\"\n\n[mcp_servers.lun]\ncommand = \"/a/lun\"\n"))
        XCTAssertTrue(AgentAutoSetup.codexHasLun(toml: "  [mcp_servers.\"lun\"]\n"))
        XCTAssertFalse(AgentAutoSetup.codexHasLun(toml: "[mcp_servers.lunar]\n[mcp_servers.other]\n"))
    }

    func testNamesTheAppsInOneLine() {
        XCTAssertEqual(AgentAutoSetup.list(["Claude Code"]), "Claude Code")
        XCTAssertEqual(AgentAutoSetup.list(["Claude Code", "Codex"]), "Claude Code and Codex")
    }

    // MARK: - what it says

    func testAsksToTurnAgentsOnAndNamesEachAppItAddsLunTo() throws {
        let both = try XCTUnwrap(AgentAutoSetup.question(on: false, adding: ["Claude Code", "Codex"]))
        XCTAssertEqual(both.title, "Let coding agents use Lun?")
        XCTAssertTrue(both.detail?.contains("adds itself to Claude Code and Codex on this Mac") == true)
        let none = try XCTUnwrap(AgentAutoSetup.question(on: false, adding: []))
        XCTAssertFalse(none.detail?.contains("adds itself") == true, "nothing is added, so nothing is said to be")
    }

    func testWithAgentsOnOnlyAsksAboutAppsThatLackLun() {
        XCTAssertNil(AgentAutoSetup.question(on: true, adding: []))
        XCTAssertEqual(AgentAutoSetup.question(on: true, adding: ["Codex"])?.title, "Add Lun to Codex?")
    }

    /// The place it sends you to is where Settings has the agents.
    func testNamesTheSettingsPageAgentsAreOn() throws {
        let item = try XCTUnwrap(SettingsIndex.items.first { $0.id == "agents" })
        let group = try XCTUnwrap(SettingsIndex.group(item.group))
        XCTAssertEqual(AgentAutoSetup.place, "Settings › \(group.page.title) › \(group.title)")
    }

    func testSaysWhichAppFailedAndWhy() {
        let said = AgentAutoSetup.report([
            ("Claude Code", .init(ok: true)),
            ("Codex", .init(ok: false, output: "Adding…", errors: "\u{1b}[31merror:\u{1b}[0m config.toml is read-only\n")),
        ])
        XCTAssertEqual(said.title, "Lun couldn't add itself to Codex")
        XCTAssertTrue(said.detail?.hasPrefix("Lun is in Claude Code. ") == true)
        XCTAssertTrue(said.detail?.hasSuffix("Codex: error: config.toml is read-only") == true, said.detail ?? "")
    }

    // MARK: - running the lines

    /// A folder to be the home of stand-ins for `claude` and `codex`.
    private func home(_ commands: [String: String]) throws -> [String: String] {
        let home = FileManager.default.temporaryDirectory.appendingPathComponent("auto-setup-\(UUID().uuidString)")
        let bin = home.appendingPathComponent("bin")
        try FileManager.default.createDirectory(at: bin, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: home) }
        for (name, script) in commands {
            let file = bin.appendingPathComponent(name)
            try "#!/bin/sh\n\(script)\n".write(to: file, atomically: true, encoding: .utf8)
            try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: file.path)
        }
        return ["HOME": home.path, "PATH": bin.path]
    }

    func testFindsTheAgentsThatAreHere() throws {
        XCTAssertEqual(AgentAutoSetup.detect(try home([:])), [])
        let without = try home(["claude": "[ \"$1 $2\" = \"mcp get\" ] && exit 1; echo '[]'", "codex": "exit 0"])
        XCTAssertEqual(AgentAutoSetup.detect(without), [.init(id: "claude", name: "Claude Code", has: false),
                                                        .init(id: "codex", name: "Codex", has: false)])
        let with = try home(["claude": "echo '[{\"id\": \"lun@lun\", \"name\": \"lun\"}]'"])
        XCTAssertEqual(AgentAutoSetup.detect(with), [.init(id: "claude", name: "Claude Code", has: true, marketplace: true)])
    }

    func testReadsCodexsOwnFolder() {
        XCTAssertEqual(AgentAutoSetup.codexConfig(["HOME": "/h"]).path, "/h/.codex/config.toml")
        XCTAssertEqual(AgentAutoSetup.codexConfig(["HOME": "/h", "CODEX_HOME": "/c"]).path, "/c/config.toml")
    }

    /// An interactive shell prints what it likes before `env` does.
    func testReadsTheEnvironmentAfterTheShellsOwnWords() {
        let said = "Welcome=back\n\u{1b}[32mhi\u{1b}[0m\nPATH=/a:/b\0NOTE=one\ntwo=2\0EMPTY=\0"
        XCTAssertEqual(AgentAutoSetup.variables(said), ["PATH": "/a:/b", "NOTE": "one\ntwo=2", "EMPTY": ""])
    }

    /// Something a shell's start-up left running holds its output open; the
    /// answer is still there as soon as the shell is done.
    func testDoesntWaitForWhatAShellLeftRunning() {
        let began = Date()
        let result = AgentAutoSetup.run("/bin/sleep 20 & echo done", ["HOME": "/", "PATH": ""])
        XCTAssertTrue(result.ok)
        XCTAssertEqual(result.output, "done\n")
        XCTAssertLessThan(Date().timeIntervalSince(began), 10)
    }

    func testStopsACommandThatTakesTooLong() {
        let began = Date()
        let result = AgentAutoSetup.run("/bin/sleep 20 && echo done", ["HOME": "/", "PATH": ""], timeout: 1)
        XCTAssertFalse(result.ok)
        XCTAssertTrue(result.why.contains("longer than 1 seconds"), result.why)
        XCTAssertLessThan(Date().timeIntervalSince(began), 10)
    }
}
