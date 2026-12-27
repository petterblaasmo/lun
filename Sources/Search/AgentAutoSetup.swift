import AppKit
import Darwin

// Developer tools downloaded is the moment someone means to work with Lun
// from an editor, so it asks then, once, whether coding agents may use Lun,
// and on a yes adds Lun's server to the command-line agents installed here
// (Claude Code, Codex) itself: the same lines Settings shows to copy
// (AgentSetup), run with your own shell's environment, so each lands where
// its own command puts it. The question names every app it will add Lun to
// before anything runs. An app that has Lun already is left as it is. Apps
// that add Lun themselves (Claude Desktop, Cursor, VS Code) keep their
// buttons in Settings: opening three apps at once would say less than it
// does.
//
// Never asked again once it has been up, whatever the answer, and never
// while you have turned agents off yourself (Preferences.agentsTurnedOff):
// that was your answer.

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

    /// A test run's stand-in for your shell's environment, which is the only
    /// one it may use: commands that are not yours, in a home that isn't.
    /// Without it, a test run never asks and never runs anything.
    static var environmentForTest: [String: String]?

    /// Asked after a package's first download, over the window in front: a
    /// sheet, since a question on its own floats over whatever app you went
    /// to while it downloaded, and stops every page in Lun until answered.
    static func offer() {
        let prefs = Shared.prefs
        let standIn = environmentForTest
        guard !Store.testing || standIn != nil, AgentSetup.hasHelper, mayAsk(prefs) else { return }
        let helper = AgentSetup.helper.path
        Task { @MainActor in
            let (environment, found) = await Task.detached(priority: .userInitiated) {
                let environment = standIn ?? shellEnvironment()
                return (environment, detect(environment))
            }.value
            // Asked again after the look round, which takes seconds: you may
            // have switched agents in Settings meanwhile.
            guard mayAsk(prefs) else { return }
            let adding = found.filter { line(for: $0, helper: helper) != nil }
            guard let asking = question(on: prefs.agents, adding: adding.map(\.name)) else { return }
            Store.settings.set(true, forKey: askedKey)
            guard await ask(asking) else { return }
            prefs.agents = true
            guard !adding.isEmpty else { return }
            let results = await Task.detached(priority: .userInitiated) {
                adding.compactMap { found -> (String, Result)? in
                    guard let text = line(for: found, helper: helper) else { return nil }
                    return (found.name, run(text, environment, timeout: 180))
                }
            }.value
            _ = await ask(report(results))
        }
    }

    private static func mayAsk(_ prefs: Preferences) -> Bool {
        !Store.settings.bool(forKey: askedKey) && !prefs.agentsTurnedOff
    }

    private static func ask(_ question: Question) async -> Bool {
        await withCheckedContinuation { done in
            question.ask(over: Links.window) { done.resume(returning: $0) }
        }
    }

    // MARK: - what it says

    /// Where all of this is, whatever you answer: it isn't asked twice.
    static let place = "Settings › Agents & Developer › Coding agents"

    /// Nil with nothing to ask: agents are on, and have Lun.
    static func question(on: Bool, adding names: [String]) -> Question? {
        let after = "You can change this in \(place)."
        let rules = "Lun asks you in its window before it lets one in, and you can stop it there."
        if on {
            guard !names.isEmpty else { return nil }
            return Question("Add Lun to \(list(names))?",
                            detail: "\(names.count == 1 ? "It" : "They") can then ask to use tabs of "
                                + "\(names.count == 1 ? "its" : "their") own. \(rules)\n\n\(after)",
                            confirm: "Add", cancel: "Not Now")
        }
        let adds = names.isEmpty ? "" : "Lun also adds itself to \(list(names)) on this Mac. "
        return Question("Let coding agents use Lun?",
                        detail: "Claude Code, Codex and other agents can then ask to use tabs of their own. "
                            + "\(rules)\n\n\(adds)\(after)",
                        confirm: "Turn On", cancel: "Not Now")
    }

    static func report(_ results: [(String, Result)]) -> Question {
        let failed = results.filter { !$0.1.ok }
        let added = results.filter(\.1.ok).map(\.0)
        guard !failed.isEmpty else {
            return Question("Lun is in \(list(added))", detail: "Start a new session there to use it.",
                            confirm: "OK", cancel: nil)
        }
        let why = failed.map { name, result in "\(name): \(result.why)" }.joined(separator: "\n\n")
        let head = added.isEmpty ? "" : "Lun is in \(list(added)). "
        return Question("Lun couldn't add itself to \(list(failed.map(\.0)))",
                        detail: head + "\(place) has the line to run yourself.\n\n" + why,
                        confirm: "OK", cancel: nil)
    }

    /// "Claude Code and Codex".
    nonisolated static func list(_ names: [String]) -> String {
        names.count < 2 ? names.joined() : names.dropLast().joined(separator: ", ") + " and " + names.last!
    }

    // MARK: - this Mac

    struct Result: Sendable {
        let ok: Bool
        var output = ""
        var errors = ""

        /// Why it failed, as the command said it: its last lines, without
        /// the codes that colour them in a terminal.
        var why: String {
            let said = [errors, output].map { text in
                text.replacingOccurrences(of: "\u{1b}\\[[0-9;?]*[A-Za-z]", with: "", options: .regularExpression)
                    .split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
            }.first { !$0.isEmpty }
            return said.map { String($0.suffix(3).joined(separator: "\n").suffix(300)) } ?? "It didn't say why."
        }
    }

    /// Each command-line agent found with `environment`, with whether it
    /// has Lun.
    nonisolated static func detect(_ environment: [String: String]) -> [Found] {
        var found: [Found] = []
        if run("command -v claude", environment).ok {
            let hasPlugin = ids(run("claude plugin list --json", environment).output, key: "id").contains { $0.hasPrefix("lun@") }
            let has = hasPlugin || run("claude mcp get lun", environment).ok
            let marketplace = ids(run("claude plugin marketplace list --json", environment).output, key: "name").contains("lun")
            found.append(Found(id: "claude", name: "Claude Code", has: has, marketplace: marketplace))
        }
        if run("command -v codex", environment).ok {
            found.append(Found(id: "codex", name: "Codex", has: codexHasLun(config: codexConfig(environment))))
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

    /// Codex keeps its servers in config.toml in its own folder (CODEX_HOME,
    /// or ~/.codex), one table each.
    nonisolated static func codexConfig(_ environment: [String: String]) -> URL {
        let folder = environment["CODEX_HOME"].flatMap { $0.isEmpty ? nil : URL(fileURLWithPath: $0) }
            ?? URL(fileURLWithPath: environment["HOME"] ?? NSHomeDirectory()).appendingPathComponent(".codex")
        return folder.appendingPathComponent("config.toml")
    }

    nonisolated static func codexHasLun(config file: URL) -> Bool {
        guard let text = try? String(contentsOf: file, encoding: .utf8) else { return false }
        return codexHasLun(toml: text)
    }

    nonisolated static func codexHasLun(toml: String) -> Bool {
        toml.split(whereSeparator: \.isNewline).contains {
            let line = $0.trimmingCharacters(in: .whitespaces)
            return line == "[mcp_servers.lun]" || line == "[mcp_servers.\"lun\"]"
        }
    }

    nonisolated static var shell: String {
        if let entry = getpwuid(getuid()), let path = entry.pointee.pw_shell {
            let shell = String(cString: path)
            if FileManager.default.isExecutableFile(atPath: shell) { return shell }
        }
        return "/bin/zsh"
    }

    /// Your shell's environment, as a Terminal window has it: the one place
    /// `claude` and `codex` are sure to be found, wherever they were
    /// installed, and where a config folder of your own is named. Both login
    /// and interactive, as Terminal's is: many have their PATH in .zshrc,
    /// which a login shell alone doesn't read. Asked for once and the
    /// commands then run by /bin/sh, so nothing your shell prints or starts
    /// as it opens gets into what they say.
    nonisolated static func shellEnvironment(_ shell: String = shell) -> [String: String] {
        let own = ProcessInfo.processInfo.environment
        for how in [["-l", "-i", "-c"], ["-l", "-c"]] {
            let said = launch(shell, how + ["/usr/bin/env -0"], own, timeout: 15)
            let found = variables(said.output)
            if found["PATH"] != nil { return found }
        }
        return own
    }

    /// What `env -0` printed, after whatever the shell printed first.
    nonisolated static func variables(_ text: String) -> [String: String] {
        var found: [String: String] = [:]
        for (index, entry) in text.split(separator: "\0").enumerated() {
            // The shell's own words end where the first variable starts.
            let entry = index == 0 ? entry.split(separator: "\n").last ?? "" : entry
            guard let equals = entry.firstIndex(of: "="), equals != entry.startIndex else { continue }
            found[String(entry[..<equals])] = String(entry[entry.index(after: equals)...])
        }
        return found
    }

    /// `text`, a line for a terminal, run with `environment`.
    nonisolated static func run(_ text: String, _ environment: [String: String], timeout: TimeInterval = 30) -> Result {
        launch("/bin/sh", ["-c", text], environment, timeout: timeout)
    }

    private nonisolated static func launch(_ path: String, _ arguments: [String], _ environment: [String: String],
                                           timeout: TimeInterval) -> Result {
        // Into files, not pipes: a pipe ends only when everything holding it
        // has, and a shell's start-up may leave something running (a prompt's
        // helper, an ssh agent) that never does.
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("lun-setup-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let out = folder.appendingPathComponent("out"), err = folder.appendingPathComponent("err")
        let process = Process()
        process.executableURL = URL(fileURLWithPath: path)
        process.arguments = arguments
        process.environment = environment
        // Not a project's folder, whose own servers would count as yours.
        process.currentDirectoryURL = URL(fileURLWithPath: environment["HOME"] ?? NSHomeDirectory())
        process.standardInput = FileHandle.nullDevice
        let done = DispatchSemaphore(value: 0)
        process.terminationHandler = { _ in done.signal() }
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true,
                                                    attributes: [.posixPermissions: 0o700])
            for file in [out, err] { try Data().write(to: file) }
            process.standardOutput = try FileHandle(forWritingTo: out)
            process.standardError = try FileHandle(forWritingTo: err)
            try process.run()
        } catch {
            return Result(ok: false, errors: error.localizedDescription)
        }
        guard done.wait(timeout: .now() + timeout) == .success else {
            // Its whole group: stopping the shell alone leaves what it was
            // waiting for at work.
            kill(-process.processIdentifier, SIGTERM)
            return Result(ok: false, errors: "It took longer than \(Int(timeout)) seconds, so Lun stopped it.")
        }
        func said(_ file: URL) -> String { (try? Data(contentsOf: file)).map { String(decoding: $0, as: UTF8.self) } ?? "" }
        return Result(ok: process.terminationStatus == 0, output: said(out), errors: said(err))
    }
}
