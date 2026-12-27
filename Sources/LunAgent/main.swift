import Foundation

// `lun`: what a coding agent runs to use the Lun you have open.
//
//     claude mcp add --scope user lun -- /Applications/Lun.app/Contents/Helpers/lun mcp
//     codex mcp add lun -- /Applications/Lun.app/Contents/Helpers/lun mcp
//
// Turn on Settings › Agents & Developer › Coding agents › "Let coding agents use Lun" first.
// Lun then listens on Agent/agent.sock in its own folder, for this user
// only, and `lun mcp` is an MCP server over stdio that speaks to it: one
// JSON-RPC message per line in and out, and one connection to Lun, opened
// at the first tool call, not before.
//
// Lun not running, the first call opens it in the background (LunLauncher),
// its window behind whatever you are using, and waits for it to listen.
//
// That first call puts a question in Lun's window: "<agent> wants to use
// Lun", Allow or Don't Allow. It waits for the answer (two minutes at a
// time; a call after that goes on waiting). Allowed, the agent works in tabs
// of its own, and the window says so until the agent is done or the person
// presses Stop. Everything that matters is decided in Lun (AgentControl),
// not here: what an agent may read or touch, which tabs, which addresses,
// what is kept back (passwords, card numbers, one-time codes, private tabs).
// This only passes requests along and says what came back.
//
// It ships inside the app (build.sh puts it in Contents/Helpers), signed
// with it, and needs nothing installed: Foundation only. It took the place
// of ./search-mcp, a Python script in the repository, and keeps its tools,
// their names and their contract (bench-mcp's): a handle names one thing
// and fails rather than finds a substitute; read_page gives roles, names,
// values and boxes; clicks are real mouse events; typing is checked against
// the field; wait_for waits on a named condition; one controller at a time.
//
//     lun mcp --world NAME    a test world's Lun (SEARCH_PROBE=NAME)
//     lun mcp --user-data-dir PATH    the Lun opened with that folder
//
// The same tools from a terminal or a script, one page and one answer a
// run (Verbs): lun check, shot, compare, lighthouse and open. And `lun
// context`, for an agent's hook: your dev tabs, without asking (DevContext).

let usage = """
    usage: lun mcp [--world NAME | --user-data-dir PATH]
           lun check|shot|compare|lighthouse|open URL [options] [--json] [--world NAME | --user-data-dir PATH]
           lun context [--json] [--world NAME | --user-data-dir PATH]

      mcp                 an MCP server over stdio, for a coding agent:
                            claude mcp add --scope user lun -- \(LunVersion.helperPath) mcp
                            codex mcp add lun -- \(LunVersion.helperPath) mcp
    \(Verbs.usage)\(DevContext.usage)  --world NAME        a test world's Lun instead of yours (or SEARCH_PROBE=NAME)
      --user-data-dir PATH  the Lun opened with that folder (Lun's --user-data-dir)
      --version           Lun's version

    Turn on Settings › Agents & Developer › Coding agents › “Let coding agents use Lun” first.

    """

let arguments = Array(CommandLine.arguments.dropFirst())

/// A test world's name, from `--world NAME` or SEARCH_PROBE, as bench-mcp
/// and the tests name them.
func world(from arguments: [String]) -> String? {
    if let at = arguments.firstIndex(of: "--world"), at + 1 < arguments.count { return arguments[at + 1] }
    return ProcessInfo.processInfo.environment["SEARCH_PROBE"]
}

/// The folder named with `--user-data-dir PATH` (or `=PATH`), spelled as
/// Lun spells it (UserDataDirectory): from where this was started, `~`
/// expanded, links followed. Lun's socket place is worked out from it.
func dataFolder(from arguments: [String]) -> String? {
    var path: String?
    if let at = arguments.firstIndex(of: "--user-data-dir"), at + 1 < arguments.count {
        path = arguments[at + 1]
    } else if let given = arguments.first(where: { $0.hasPrefix("--user-data-dir=") }) {
        path = String(given.dropFirst("--user-data-dir=".count))
    }
    guard let path, !path.trimmingCharacters(in: .whitespaces).isEmpty else { return nil }
    let expanded = (path as NSString).expandingTildeInPath
    let url = expanded.hasPrefix("/")
        ? URL(fileURLWithPath: expanded, isDirectory: true)
        : URL(fileURLWithPath: FileManager.default.currentDirectoryPath, isDirectory: true)
            .appendingPathComponent(expanded, isDirectory: true)
    return url.standardizedFileURL.resolvingSymlinksInPath().standardizedFileURL.path
}

switch arguments.first {
case "mcp":
    let lun = LunConnection(world: world(from: arguments), dataFolder: dataFolder(from: arguments))
    MCPServer(lun: lun).serve()
case "context":
    exit(DevContext.run(Array(arguments.dropFirst()), world: world(from: arguments), dataFolder: dataFolder(from: arguments)))
case let verb? where Verbs.names.contains(verb):
    exit(Verbs.run(verb, Array(arguments.dropFirst()), world: world(from: arguments), dataFolder: dataFolder(from: arguments)))
case "--version", "version":
    print(LunVersion.current)
case "help", "--help", "-h":
    print(usage, terminator: "")
default:
    FileHandle.standardError.write(Data(usage.utf8))
    exit(64)
}
