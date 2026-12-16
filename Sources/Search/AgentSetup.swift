import AppKit

// How an agent's app is told about Lun: one line for each kind of client,
// with this copy's own helper in it (build.sh puts it in
// Contents/Helpers/lun), shown under "Let coding agents use Lun" while it
// is on, to copy. Here, the exact line, never a button that runs it. Once,
// after developer tools are first downloaded, Lun offers to run these
// lines itself, naming each app before anything runs (AgentAutoSetup).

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

    static var helper: URL {
        if Store.testing, let helperForTest { return helperForTest }
        return helper(bundle: Bundle.main.bundleURL, executable: Bundle.main.executableURL)
    }
    /// A helper the offscreen pictures name, which a test runner has none
    /// of: taken as there without looking. Test runs only.
    static var helperForTest: URL?

    /// Whether this copy has its helper to hand out.
    static var hasHelper: Bool {
        (Store.testing && helperForTest != nil) || FileManager.default.isExecutableFile(atPath: helper.path)
    }

    /// Where the Claude Code plugin's launcher looks for Lun first
    /// (plugins/lun/bin/lun-mcp): a copy anywhere else is given its own
    /// path instead, which the plugin would only find by Spotlight.
    static let pluginFinds = ["/Applications/Lun.app", NSHomeDirectory() + "/Applications/Lun.app"]

    /// The plugin, from this repository's marketplace: Lun's server, the
    /// skill that says how to use it, and your dev servers' errors before
    /// each prompt. Both commands are the user's own scope by default.
    static let pluginMarketplaceLine = "claude plugin marketplace add petterblaasmo/lun"
    static let pluginInstallLine = "claude plugin install lun@lun"
    static let pluginLine = pluginMarketplaceLine + " && " + pluginInstallLine

    static func clients(helper path: String) -> [Client] {
        let shell = quoted(path)
        let app = URL(fileURLWithPath: path).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().path
        // `claude mcp add` on its own adds a server to the project it is
        // typed in, and nowhere else: "every project" needs --scope user.
        let claude = pluginFinds.contains(app)
            ? Client(id: "claude", name: "Claude Code", text: pluginLine, paste: "a terminal",
                     more: "Run it in a terminal once. Claude Code then has Lun in every project, with a skill for "
                         + "using it and your dev servers' errors before each prompt.")
            : Client(id: "claude", name: "Claude Code", text: "claude mcp add --scope user lun -- \(shell) mcp",
                     paste: "a terminal",
                     more: "Run it in a terminal once; Claude Code then has Lun in every project.")
        return [
            claude,
            Client(id: "codex", name: "Codex and ChatGPT", text: "codex mcp add lun -- \(shell) mcp",
                   paste: "a terminal",
                   more: "Run it in a terminal once. The ChatGPT app reads the same settings as Codex."),
            Client(id: "other", name: "Other apps",
                   text: "\"lun\": {\"command\": \(json(path)), \"args\": [\"mcp\"]}",
                   paste: "the app's list of MCP servers",
                   more: "For any other app that keeps its MCP servers in a JSON file, such as Gemini CLI: "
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

// MARK: - apps that add Lun themselves

// For three apps, a button that hands Lun to the app, which asks you
// itself before it adds anything: Claude Desktop opens an extension bundle
// (.mcpb), Cursor and VS Code their install links. Lun still writes to no
// other app's settings. Each is offered only when that app is installed.

extension AgentSetup {
    struct Installer: Equatable, Identifiable {
        let id: String
        let name: String
        let bundleID: String
        let more: String
    }

    static let installers = [
        Installer(id: "claude-desktop", name: "Claude Desktop", bundleID: "com.anthropic.claudefordesktop",
                  more: "Opens Lun as an extension in Claude Desktop, which asks you before it adds it."),
        Installer(id: "cursor", name: "Cursor", bundleID: "com.todesktop.230313mzl4w4u92",
                  more: "Opens Cursor's own install page for Lun, which asks you before it adds it."),
        Installer(id: "vscode", name: "VS Code", bundleID: "com.microsoft.VSCode",
                  more: "Opens VS Code's own install page for Lun, which asks you before it adds it."),
    ]

    /// Only what a URL's query may hold as it is, as JavaScript's
    /// encodeURIComponent leaves it.
    static func component(_ text: String) -> String {
        let kept = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-_.!~*'()")
        return text.addingPercentEncoding(withAllowedCharacters: kept) ?? ""
    }

    private static func compact(_ object: [String: Any]) -> String {
        guard let data = try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys, .withoutEscapingSlashes]) else { return "{}" }
        return String(decoding: data, as: UTF8.self)
    }

    /// Cursor's install link: the server, as JSON, in base64.
    static func cursorLink(helper path: String) -> URL? {
        let config = Data(compact(["command": path, "args": ["mcp"]]).utf8).base64EncodedString()
        return URL(string: "cursor://anysphere.cursor-deeplink/mcp/install?name=lun&config=\(component(config))")
    }

    /// VS Code's install link: the server, as JSON, in the query.
    static func vscodeLink(helper path: String) -> URL? {
        URL(string: "vscode:mcp/install?" + component(compact(["name": "lun", "type": "stdio", "command": path, "args": ["mcp"]])))
    }

    /// Claude Desktop's extension bundle (MCPB 0.3): a manifest, a script
    /// that hands over to this copy's helper, and `icon` (a PNG) for Claude
    /// Desktop to show, zipped. In `folder`.
    static func bundle(helper path: String, version: String, icon: Data? = nil, in folder: URL) throws -> URL {
        let root = folder.appendingPathComponent("lun-bundle", isDirectory: true)
        try? FileManager.default.removeItem(at: root)
        try FileManager.default.createDirectory(at: root.appendingPathComponent("server"), withIntermediateDirectories: true)
        var manifest: [String: Any] = [
            "manifest_version": "0.3",
            "name": "lun",
            "display_name": "Lun",
            "version": version,
            "description": "Lun's browser for Claude: headless tabs, developer tools, checks and screenshots, in the Lun on this Mac.",
            "author": ["name": "Lun"],
            "homepage": "https://lunbrowser.com",
            "server": [
                "type": "binary",
                "entry_point": "server/lun",
                "mcp_config": ["command": "${__dirname}/server/lun", "args": ["mcp"], "env": [String: String]()],
            ],
            "tools_generated": true,
            "compatibility": ["platforms": ["darwin"]],
        ]
        if let icon {
            try icon.write(to: root.appendingPathComponent("icon.png"))
            manifest["icon"] = "icon.png"
        }
        let data = try JSONSerialization.data(withJSONObject: manifest, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
        try data.write(to: root.appendingPathComponent("manifest.json"))
        // In this script's place (exec), so Claude Desktop stays the
        // helper's parent.
        let script = root.appendingPathComponent("server/lun")
        try "#!/bin/sh\nexec \(quoted(path)) \"$@\"\n".write(to: script, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: script.path)
        let out = folder.appendingPathComponent("lun.mcpb")
        try? FileManager.default.removeItem(at: out)
        let zip = Process()
        zip.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
        zip.arguments = ["-c", "-k", "--norsrc", root.path, out.path]
        try zip.run()
        zip.waitUntilExit()
        try? FileManager.default.removeItem(at: root)
        guard zip.terminationStatus == 0 else {
            throw NSError(domain: "Lun", code: Int(zip.terminationStatus), userInfo: [NSLocalizedDescriptionKey: "The bundle couldn't be made"])
        }
        return out
    }

    /// This Lun's icon as a 512-point PNG, for Claude Desktop's list.
    static func appIcon() -> Data? {
        let image = NSWorkspace.shared.icon(forFile: Bundle.main.bundlePath)
        guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 512, pixelsHigh: 512, bitsPerSample: 8,
                                         samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                                         bytesPerRow: 0, bitsPerPixel: 0) else { return nil }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        image.draw(in: NSRect(x: 0, y: 0, width: 512, height: 512))
        NSGraphicsContext.restoreGraphicsState()
        return rep.representation(using: .png, properties: [:])
    }

    /// One way to connect an app: a line to copy, or an app that adds Lun
    /// itself. Each app once.
    enum Way: Equatable, Identifiable {
        case copy(Client)
        case add(Installer)

        var id: String {
            switch self {
            case .copy(let client): return client.id
            case .add(let installer): return installer.id
            }
        }
    }

    /// What Settings offers, one row an app: the command-line agents' lines,
    /// then the apps installed here that add Lun themselves, then the line
    /// for any other app, last.
    static func ways(helper path: String, installed: (Installer) -> Bool) -> [Way] {
        let lines = clients(helper: path)
        return lines.filter { $0.id != "other" }.map(Way.copy)
            + installers.filter(installed).map(Way.add)
            + lines.filter { $0.id == "other" }.map(Way.copy)
    }

    /// Where each installed app is.
    static func installed(_ installer: Installer) -> URL? {
        NSWorkspace.shared.urlForApplication(withBundleIdentifier: installer.bundleID)
    }

    /// Lun handed to the app, which asks you.
    @MainActor
    static func install(_ installer: Installer, helper path: String) throws {
        switch installer.id {
        case "claude-desktop":
            guard let app = installed(installer) else { return }
            let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.0.0"
            let folder = FileManager.default.temporaryDirectory.appendingPathComponent("Lun", isDirectory: true)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let made = try bundle(helper: path, version: version, icon: appIcon(), in: folder)
            NSWorkspace.shared.open([made], withApplicationAt: app, configuration: NSWorkspace.OpenConfiguration())
        case "cursor":
            if let link = cursorLink(helper: path) { NSWorkspace.shared.open(link) }
        default:
            if let link = vscodeLink(helper: path) { NSWorkspace.shared.open(link) }
        }
    }
}
