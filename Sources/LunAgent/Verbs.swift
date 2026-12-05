import Foundation

// `lun check`, `lun shot`, `lun compare`, `lun lighthouse` and `lun open`:
// one page, one answer, from a terminal or a script, with the MCP server's
// own tools (MCPServer.tools). Each run is a connection of its own: Lun asks
// in its window as it asks an agent, the page is a headless tab of its own
// (but open's, left in your window), and it lets go when done. A summary
// for a person, or --json for a program; the exit status says whether
// anything was found: 0 nothing, 1 something, 2 Lun said no or failed.

enum Verbs {
    static let names: Set<String> = ["check", "shot", "compare", "lighthouse", "open"]

    struct Usage: Error { let message: String }

    /// What follows a verb: its addresses and files in order, `--flag`s, and
    /// `--name value`s for the names in `valued`.
    struct Parsed {
        var positional: [String] = []
        var flags: Set<String> = []
        var values: [String: String] = [:]

        func number(_ name: String) throws -> Double? {
            guard let text = values[name] else { return nil }
            guard let value = Double(text) else { throw Usage(message: "--\(name) takes a number") }
            return value
        }

        func list(_ name: String) -> [String]? {
            values[name].map { $0.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty } }
        }
    }

    static func parse(_ arguments: [String], valued: Set<String>, flags known: Set<String>) throws -> Parsed {
        var out = Parsed()
        var index = 0
        while index < arguments.count {
            let argument = arguments[index]
            index += 1
            guard argument.hasPrefix("--") else {
                out.positional.append(argument)
                continue
            }
            let name = String(argument.dropFirst(2))
            // Which Lun, read by main.swift.
            if name.hasPrefix("user-data-dir=") { continue }
            if name == "world" || name == "user-data-dir" || valued.contains(name) {
                guard index < arguments.count else { throw Usage(message: "--\(name) needs a value") }
                if name != "world" && name != "user-data-dir" { out.values[name] = arguments[index] }
                index += 1
            } else if known.contains(name) {
                out.flags.insert(name)
            } else {
                throw Usage(message: "unknown option --\(name)")
            }
        }
        return out
    }

    /// The verb run, its answer printed: the exit status.
    static func run(_ verb: String, _ arguments: [String], world: String?, dataFolder: String? = nil) -> Int32 {
        let lun = LunConnection(world: world, dataFolder: dataFolder)
        lun.client = "lun \(verb) (command line)"
        let server = MCPServer(lun: lun)
        var json = arguments.contains("--json")
        do {
            let parsed: Parsed
            switch verb {
            case "check":
                parsed = try parse(arguments, valued: ["width"], flags: ["json", "dark", "light", "no-accessibility"])
            case "shot":
                parsed = try parse(arguments, valued: ["widths", "schemes", "out"], flags: ["json", "full"])
            case "compare":
                parsed = try parse(arguments, valued: ["width", "tolerance", "threshold"], flags: ["json", "dark", "light", "full", "update"])
            case "lighthouse":
                parsed = try parse(arguments, valued: ["categories", "out"], flags: ["json", "mobile", "snapshot"])
            default:
                parsed = try parse(arguments, valued: [], flags: ["json"])
            }
            json = parsed.flags.contains("json")
            guard let address = parsed.positional.first else { throw Usage(message: "lun \(verb) needs an address") }
            if verb == "compare", parsed.positional.count < 2 { throw Usage(message: "lun compare needs an address and a .png file") }
            if let widths = parsed.list("widths"), widths.contains(where: { Double($0) == nil }) {
                throw Usage(message: "--widths takes numbers, such as 375,1280")
            }
            for name in ["width", "tolerance", "threshold"] { _ = try parsed.number(name) }
            if parsed.flags.isSuperset(of: ["dark", "light"]) { throw Usage(message: "--dark or --light, not both") }
            if isatty(2) == 1 { note("waiting for Lun (allow it in Lun's window if it asks)") }
            defer { _ = try? MCPServer.disconnect(server, [:]) }
            let (answer, found) = try perform(verb, address, parsed, server)
            if json {
                print(MCPServer.json(answer))
            } else {
                print(summary(verb, answer), terminator: "")
            }
            return found ? 1 : 0
        } catch let usage as Usage {
            note(usage.message + " (lun help lists the commands)")
            return 64
        } catch let refusal as Refusal {
            if json {
                print(MCPServer.json(refusal.said))
            } else {
                note(refusal.message + (refusal.hint.isEmpty ? "" : " (\(refusal.hint))"))
            }
            return 2
        } catch {
            note("\(error)")
            return 2
        }
    }

    /// The tool's answer, as one object.
    static func tool(_ name: String, _ arguments: [String: Any], _ server: MCPServer) throws -> [String: Any] {
        guard let tool = MCPServer.tools.first(where: { $0.name == name }) else { throw Refusal("no_tool", name) }
        let out = try tool.run(server, arguments)
        if let answer = out as? [String: Any] { return answer }
        let text = (out as? [[String: Any]])?.last { $0["type"] as? String == "text" }?["text"] as? String ?? "{}"
        return (try? JSONSerialization.jsonObject(with: Data(text.utf8))) as? [String: Any] ?? [:]
    }

    /// Opens the page and runs the verb on it: the answer, and whether it
    /// found something.
    static func perform(_ verb: String, _ address: String, _ parsed: Parsed,
                        _ server: MCPServer) throws -> (answer: [String: Any], found: Bool) {
        var open: [String: Any] = ["url": address]
        // Its own tab to check or picture, never a dev tab of the person's.
        if verb == "open" { open["live"] = true } else { open["new"] = true }
        if verb == "check", let width = try parsed.number("width") { open["width"] = width }
        let opened = try tool("open_tab", open, server)
        let page = opened["page"] as? String ?? ""
        switch verb {
        case "open":
            return (opened, false)
        case "check":
            if let scheme = scheme(parsed) { _ = try tool("emulate", ["page": page, "color_scheme": scheme], server) }
            let answer = try tool("check", ["page": page, "accessibility": !parsed.flags.contains("no-accessibility")], server)
            return (answer, answer["ok"] as? Bool != true)
        case "shot":
            var arguments: [String: Any] = ["page": page, "inline": false, "full": parsed.flags.contains("full")]
            if let widths = parsed.list("widths") { arguments["widths"] = widths.compactMap(Double.init) }
            if let schemes = parsed.list("schemes") { arguments["color_schemes"] = schemes }
            var answer = try tool("screenshots", arguments, server)
            answer["shots"] = try kept(answer["shots"] as? [[String: Any]] ?? [], address: address,
                                       in: parsed.values["out"] ?? ".")
            return (answer, false)
        case "compare":
            var arguments: [String: Any] = ["page": page, "file": parsed.positional[1], "inline": false,
                                            "full": parsed.flags.contains("full"), "update": parsed.flags.contains("update")]
            if let width = try parsed.number("width") { arguments["width"] = width }
            if let scheme = scheme(parsed) { arguments["color_scheme"] = scheme }
            if let tolerance = try parsed.number("tolerance") { arguments["tolerance"] = tolerance }
            if let threshold = try parsed.number("threshold") { arguments["threshold"] = threshold }
            let answer = try tool("compare_screenshot", arguments, server)
            return (answer, answer["same"] as? Bool == false)
        default:
            var arguments: [String: Any] = ["page": page, "mode": parsed.flags.contains("snapshot") ? "snapshot" : "navigation",
                                            "form_factor": parsed.flags.contains("mobile") ? "mobile" : "desktop"]
            if let categories = parsed.list("categories") { arguments["categories"] = categories }
            var answer = try tool("lighthouse", arguments, server)
            if let out = parsed.values["out"], let report = answer["reportFile"] as? String {
                let target = URL(fileURLWithPath: (out as NSString).expandingTildeInPath)
                try? FileManager.default.removeItem(at: target)
                try FileManager.default.copyItem(at: URL(fileURLWithPath: report), to: target)
                answer["reportFile"] = target.path
            }
            return (answer, false)
        }
    }

    /// --dark or --light, when either is given.
    static func scheme(_ parsed: Parsed) -> String? {
        parsed.flags.contains("dark") ? "dark" : parsed.flags.contains("light") ? "light" : nil
    }

    /// Each picture moved from the temporary folder to `folder`, named for
    /// the page, its width and scheme: localhost-3000-375-dark.png.
    static func kept(_ shots: [[String: Any]], address: String, in folder: String) throws -> [[String: Any]] {
        let place = URL(fileURLWithPath: (folder as NSString).expandingTildeInPath, isDirectory: true)
        try FileManager.default.createDirectory(at: place, withIntermediateDirectories: true)
        let name = slug(address)
        return try shots.map { shot in
            var shot = shot
            guard let file = shot["file"] as? String else { return shot }
            let target = place.appendingPathComponent("\(name)-\(shot["width"] ?? 0)-\(shot["color_scheme"] ?? "").png")
            try? FileManager.default.removeItem(at: target)
            try FileManager.default.moveItem(at: URL(fileURLWithPath: file), to: target)
            shot["file"] = target.path
            return shot
        }
    }

    /// An address as a file name: its host, port and path, letters, digits
    /// and dashes only.
    static func slug(_ address: String) -> String {
        let url = URL(string: address)
        var text = [url?.host, url?.port.map(String.init), url?.path].compactMap { $0 }.joined(separator: "-")
        if text.isEmpty { text = address }
        let cleaned = text.lowercased().map { $0.isLetter || $0.isNumber ? $0 : "-" }
        let joined = String(cleaned).split(separator: "-").joined(separator: "-")
        return joined.isEmpty ? "page" : String(joined.prefix(60))
    }

    // MARK: - for a person

    static func summary(_ verb: String, _ answer: [String: Any]) -> String {
        switch verb {
        case "check": return checked(answer)
        case "shot":
            return (answer["shots"] as? [[String: Any]] ?? []).map { shot in
                "\(shot["width"] ?? 0) \(shot["color_scheme"] ?? "")  \(shot["file"] ?? "")\n"
            }.joined()
        case "compare":
            let file = answer["file"] as? String ?? ""
            if answer["created"] as? Bool == true { return "saved \(file) as the baseline\n" }
            if answer["updated"] as? Bool == true { return "updated the baseline \(file)\n" }
            var text = answer["same"] as? Bool == true ? "same" : "changed"
            text += " \(answer["changedPercent"] ?? 0)% of the pixels"
            if let box = answer["changedBox"] as? [String: Any] {
                text += ", within \(box["width"] ?? 0)×\(box["height"] ?? 0) at \(box["x"] ?? 0),\(box["y"] ?? 0)"
            }
            if let saved = answer["savedPixels"] as? String { text += " (saved \(saved), now \(answer["pixels"] ?? ""))" }
            text += "\n"
            if let diff = answer["diffFile"] as? String { text += "diff: \(diff)\n" }
            return text
        case "lighthouse":
            let scores = answer["scores"] as? [String: Any] ?? [:]
            var text = ["performance", "accessibility", "best-practices", "seo"].compactMap { name in
                scores[name].map { "\(name) \($0)" }
            }.joined(separator: " · ") + "\n"
            for audit in answer["failing"] as? [[String: Any]] ?? [] {
                text += "  \(audit["category"] ?? "")  \(audit["id"] ?? "")  \(audit["title"] ?? "")\n"
            }
            if let report = answer["reportFile"] as? String { text += "report: \(report)\n" }
            return text
        default:
            return "opened \(answer["url"] ?? "") in Lun's window\n"
        }
    }

    static func checked(_ answer: [String: Any]) -> String {
        let url = answer["url"] as? String ?? ""
        if answer["ok"] as? Bool == true { return "✓ nothing wrong on \(url)\n" }
        let count = answer["problems"] as? Int ?? 0
        var lines = ["✗ \(count) problem\(count == 1 ? "" : "s") on \(url)"]
        for message in answer["consoleErrors"] as? [[String: Any]] ?? [] {
            var place = ""
            if let source = message["url"] as? String, let line = message["line"] {
                place = "  (\(URL(string: source)?.lastPathComponent ?? source):\(line))"
            }
            lines.append("  console error   \(oneLine(message["text"]))\(place)")
        }
        for request in answer["failedRequests"] as? [[String: Any]] ?? [] {
            let status = request["status"].map { "\($0)" } ?? (request["error"] as? String ?? "failed")
            lines.append("  request failed  \(request["method"] ?? "GET") \(request["url"] ?? "") → \(status)")
        }
        for image in answer["brokenImages"] as? [[String: Any]] ?? [] {
            lines.append("  broken image    \(image["src"] ?? "")")
        }
        if let overflow = answer["overflow"] as? [String: Any] {
            let elements = (overflow["elements"] as? [[String: Any]] ?? []).map { "\($0["selector"] ?? "") (\($0["width"] ?? 0)px)" }
            let hidden = overflow["hidden"] as? Bool == true ? ", clipped by the page" : ""
            lines.append("  overflow        \(overflow["pageWidth"] ?? 0)px wide in a \(overflow["viewportWidth"] ?? 0)px window\(hidden): "
                         + elements.joined(separator: ", "))
        }
        if let accessibility = answer["accessibility"] as? [String: Any] {
            let failing = (accessibility["failing"] as? [[String: Any]] ?? []).compactMap { $0["id"] as? String }
            if !failing.isEmpty {
                lines.append("  accessibility   \(accessibility["score"] ?? "?"): \(failing.joined(separator: ", "))")
            }
        }
        if let unread = answer["unread"] as? [String] { lines.append("  couldn't read   \(unread.joined(separator: ", "))") }
        return lines.joined(separator: "\n") + "\n"
    }

    static func oneLine(_ value: Any?) -> String {
        let text = (value as? String ?? "").split(whereSeparator: \.isNewline).first.map(String.init) ?? ""
        return text.count > 160 ? String(text.prefix(159)) + "…" : text
    }

    static func note(_ words: String) {
        FileHandle.standardError.write(Data("lun: \(words)\n".utf8))
    }

    static let usage = """
          check URL           what's wrong with the page: console errors, failed requests, broken
                              images, content wider than the page, accessibility (exit 1 if any)
                                --width N  --dark|--light  --no-accessibility
          shot URL            PNGs at each width in light and dark, saved in --out (default .)
                                --widths 375,1280  --schemes light,dark  --full  --out DIR
          compare URL FILE    compare with a saved PNG, saved the first time (exit 1 if changed)
                                --width N  --dark|--light  --full  --update  --tolerance PERCENT  --threshold 0-1
          lighthouse URL      Lighthouse's scores and failing audits
                                --categories performance,accessibility,best-practices,seo
                                --mobile  --snapshot  --out report.json
          open URL            open the page in a tab of yours in Lun's window, and leave it there
          --json              the answer as JSON

        """
}
