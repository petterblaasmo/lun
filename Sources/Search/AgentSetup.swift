import Foundation

// How an agent's app is told about Lun: one line for each kind of client,
// with this copy's own helper in it (build.sh puts it in
// Contents/Helpers/lun), shown under "Let coding agents use Lun" while it
// is on, to copy. The exact line, never a button that runs it: you see
// what goes into another app before it goes, and nothing here writes to
// another app's settings.

enum AgentSetup {
    /// One kind of client, and what to paste into it.
    struct Client: Equatable, Identifiable {
        let id: String
        let name: String
        /// The line to copy.
        let text: String
        /// Where it goes, for the word that says it was copied.
        let paste: String
        let more: String
    }

    /// The helper this copy of Lun carries: inside the app, or beside the
    /// binary for a `swift build` run.
    static func helper(bundle: URL, executable: URL?) -> URL {
        if bundle.pathExtension == "app" { return bundle.appendingPathComponent("Contents/Helpers/lun") }
        return (executable ?? bundle).deletingLastPathComponent().appendingPathComponent("lun")
    }

    static var helper: URL { helper(bundle: Bundle.main.bundleURL, executable: Bundle.main.executableURL) }

    static func clients(helper path: String) -> [Client] {
        let shell = quoted(path)
        return [
            Client(id: "claude", name: "Claude Code", text: "claude mcp add lun -- \(shell) mcp",
                   paste: "a terminal",
                   more: "Run it in a terminal once; Claude Code then has Lun in every project."),
            Client(id: "codex", name: "Codex and ChatGPT", text: "codex mcp add lun -- \(shell) mcp",
                   paste: "a terminal",
                   more: "Run it in a terminal once. The ChatGPT app reads the same settings as Codex."),
            Client(id: "other", name: "Other apps",
                   text: "\"lun\": {\"command\": \(json(path)), \"args\": [\"mcp\"]}",
                   paste: "the app's list of MCP servers",
                   more: "Claude Desktop, Cursor, VS Code and Gemini CLI keep their MCP servers in a JSON file: "
                       + "this goes in that list, beside the others."),
        ]
    }

    /// A path as a shell takes it: as it is when that's safe, in single
    /// quotes otherwise.
    static func quoted(_ path: String) -> String {
        let safe = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789/._-+@%:,")
        if !path.isEmpty, path.unicodeScalars.allSatisfy(safe.contains) { return path }
        return "'" + path.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }

    /// A string as JSON writes it, quotes included.
    static func json(_ text: String) -> String {
        guard let data = try? JSONSerialization.data(withJSONObject: [text], options: [.withoutEscapingSlashes]) else { return "\"\"" }
        let array = String(decoding: data, as: UTF8.self)
        return String(array.dropFirst().dropLast())
    }
}
