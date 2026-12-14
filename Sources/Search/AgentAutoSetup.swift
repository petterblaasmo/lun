import AppKit
import Darwin

// Developer tools downloaded is the moment someone means to work with Lun
// from an editor, so it asks then, once, whether coding agents may use Lun,
// and on a yes adds Lun's server to the command-line agents installed here
// (Claude Code, Codex) itself: the same lines Settings shows to copy
// (AgentSetup), run in your login shell, so each lands where its own
// command puts it. The question names every app it will add Lun to before
// anything runs. An app that has Lun already is left as it is. Apps that
// add Lun themselves (Claude Desktop, Cursor, VS Code) keep their buttons
// in Settings: opening three apps at once would say less than it does.
//
// Never asked again once answered, and never while you have turned agents
// off yourself (Preferences.agentsTurnedOff): that was your answer.

@MainActor
enum AgentAutoSetup {
    static let askedKey = "agents.offeredWithDevTools"

    /// What was found on this Mac, for one command-line agent.
    struct Found: Equatable {
        let id: String
        let name: String
        /// Lun is in its servers already.
        let has: Bool
        /// The Claude Code plugin's marketplace is added already.
        var marketplace = false
    }

    /// The line run for one agent: AgentSetup's, less a marketplace step
    /// that's done already.
    nonisolated static func line(for found: Found, helper path: String) -> String? {
        guard !found.has, let client = AgentSetup.clients(helper: path).first(where: { $0.id == found.id }) else { return nil }
        if found.id == "claude", client.text == AgentSetup.pluginLine, found.marketplace {
            return AgentSetup.pluginInstallLine
        }
        return client.text
    }

    /// Asked after a package's first download.
    static func offer() {
        let prefs = Shared.prefs
        let store = UserDefaults.standard
        guard !Store.testing, AgentSetup.hasHelper, !store.bool(forKey: askedKey),
              !prefs.agentsTurnedOff else { return }
        let helper = AgentSetup.helper.path
        Task { @MainActor in
            let found = await Task.detached(priority: .userInitiated) { detect() }.value
            let adding = found.filter { line(for: $0, helper: helper) != nil }
            if prefs.agents, adding.isEmpty { return }
            store.set(true, forKey: askedKey)
            let names = adding.map(\.name)
            var detail = "Claude Code, Codex and other agents can then ask to use tabs of their own. Lun asks you "
                + "in its window before each one starts, and you can stop it there."
            if !names.isEmpty {
                detail += "\n\nLun adds itself to \(list(names)) on this Mac, as Settings › About › Developer shows."
            }
            let title = prefs.agents ? "Add Lun to \(list(names))?" : "Let coding agents use Lun?"
            guard Question(title, detail: detail, confirm: prefs.agents ? "Add" : "Turn On", cancel: "Not Now").run() else { return }
            prefs.agents = true
            guard !adding.isEmpty else { return }
            let results = await Task.detached(priority: .userInitiated) {
                adding.compactMap { found -> (String, Result)? in
                    guard let text = line(for: found, helper: helper) else { return nil }
                    return (found.name, run(text, timeout: 180))
                }
            }.value
            report(results)
        }
    }

    /// "Claude Code and Codex".
    nonisolated static func list(_ names: [String]) -> String {
        names.count < 2 ? names.joined() : names.dropLast().joined(separator: ", ") + " and " + names.last!
    }

    private static func report(_ results: [(String, Result)]) {
        let failed = results.filter { !$0.1.ok }
        let added = results.filter(\.1.ok).map(\.0)
        if failed.isEmpty {
            _ = Question("Lun is in \(list(added))", detail: "Start a new session there to use it.",
                         confirm: "OK", cancel: nil).run()
        } else {
            let why = failed.map { "\($0.0): \($0.1.output.suffix(300))" }.joined(separator: "\n\n")
            let head = added.isEmpty ? "" : "Lun is in \(list(added)). "
            _ = Question("Lun couldn't add itself to \(list(failed.map(\.0)))",
                         detail: head + "Settings › About › Developer has the line to run yourself.\n\n" + why,
                         confirm: "OK", cancel: nil).run()
        }
    }

    // MARK: - this Mac

    struct Result: Sendable {
        let ok: Bool
        let output: String
    }

    /// Each command-line agent found in your login shell, with whether it
    /// has Lun.
    nonisolated static func detect() -> [Found] {
        var found: [Found] = []
        if run("command -v claude").ok {
            let plugins = run("claude plugin list --json").output
            let hasPlugin = ids(plugins, key: "id").contains { $0.hasPrefix("lun@") }
            let has = hasPlugin || run("claude mcp get lun").ok
            let marketplace = ids(run("claude plugin marketplace list --json").output, key: "name").contains("lun")
            found.append(Found(id: "claude", name: "Claude Code", has: has, marketplace: marketplace))
        }
        if run("command -v codex").ok {
            found.append(Found(id: "codex", name: "Codex", has: codexHasLun()))
        }
        return found
    }

    /// The `key` of each object in a JSON list, or none.
    nonisolated static func ids(_ json: String, key: String) -> [String] {
        // The CLI may print a line before the list; it starts at its "[".
        guard let start = json.firstIndex(of: "["),
              let list = try? JSONSerialization.jsonObject(with: Data(json[start...].utf8)) as? [[String: Any]]
        else { return [] }
        return list.compactMap { $0[key] as? String }
    }

    /// Codex keeps its servers in ~/.codex/config.toml, one table each.
    nonisolated static func codexHasLun(config: URL? = nil) -> Bool {
        let file = config ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent(".codex/config.toml")
        guard let text = try? String(contentsOf: file, encoding: .utf8) else { return false }
        return codexHasLun(toml: text)
    }

    nonisolated static func codexHasLun(toml: String) -> Bool {
        toml.split(whereSeparator: \.isNewline).contains {
            let line = $0.trimmingCharacters(in: .whitespaces)
            return line == "[mcp_servers.lun]" || line == "[mcp_servers.\"lun\"]"
        }
    }

    /// Your login shell, as Terminal opens it: the one place `claude` and
    /// `codex` are sure to be found, wherever they were installed.
    nonisolated static var shell: String {
        if let entry = getpwuid(getuid()), let path = entry.pointee.pw_shell {
            let shell = String(cString: path)
            if FileManager.default.isExecutableFile(atPath: shell) { return shell }
        }
        return "/bin/zsh"
    }

    /// `text` run in the login shell; what it printed, both streams.
    nonisolated static func run(_ text: String, timeout: TimeInterval = 30) -> Result {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: shell)
        process.arguments = ["-l", "-c", text]
        process.standardInput = FileHandle.nullDevice
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = pipe
        var output = Data()
        let reading = DispatchGroup()
        reading.enter()
        DispatchQueue.global(qos: .utility).async {
            output = pipe.fileHandleForReading.readDataToEndOfFile()
            reading.leave()
        }
        do { try process.run() } catch { return Result(ok: false, output: error.localizedDescription) }
        let done = DispatchSemaphore(value: 0)
        process.terminationHandler = { _ in done.signal() }
        if done.wait(timeout: .now() + timeout) == .timedOut {
            process.terminate()
            reading.wait()
            return Result(ok: false, output: "Took longer than \(Int(timeout)) seconds.")
        }
        reading.wait()
        return Result(ok: process.terminationStatus == 0, output: String(decoding: output, as: UTF8.self))
    }
}
