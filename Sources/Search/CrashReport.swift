import Foundation

// A crash of Lun's, read from the report macOS wrote on this Mac
// (~/Library/Logs/DiagnosticReports, "Lun-<when>.ips"): a line of JSON that
// says whose it is, and then the report, more JSON.
//
// That file has a person in it: their name in every path, the Mac's name and
// a key that is the same in all of its reports. So nothing is ever taken out
// of it to make the text Lun shows. The text is built the other way, from the
// few fields named here (`init`), and what isn't named isn't there. The one
// field written in words, the reason, can hold anything a page or a file had
// in it, and goes through `Scrub`.

struct CrashReport: Equatable {
    struct Frame: Equatable {
        /// "Lun", "AppKit".
        let image: String
        /// Of the system's own code, by name. Lun's are left as places: its
        /// names are stripped from what is shipped, and the nearest one that
        /// is left is the wrong one.
        let symbol: String?
        /// Past `symbol`, or into the image without one.
        let offset: UInt64
        /// Where the image was loaded, for Lun's own.
        let base: UInt64?
    }

    var version: String
    var build: String
    var system: String?
    var arch: String?
    /// The Intel build on Apple silicon.
    var translated = false
    var when: Date
    /// As the clock said there, without the zone.
    var clock: String
    /// How long Lun had been open.
    var ran: TimeInterval?
    /// "EXC_BREAKPOINT, SIGTRAP".
    var type: String
    /// In words: what macOS says of it, an exception's reason.
    var reasons: [String] = []
    /// "Thread 0, com.apple.main-thread", or that these are where an
    /// exception was thrown.
    var place: String
    var frames: [Frame]
    /// Lun's own code in memory: what the names are looked up with later
    /// (`atos -o Lun.dSYM… -l <base> <address>`).
    var uuid: String?
    var base: UInt64?

    // MARK: - reading

    /// Nil for anything but a crash of this app's on this Mac: another
    /// app's, a page's process (com.apple.WebKit.WebContent), Lun for iPhone
    /// in Xcode's simulator, which has the same name and identifier, or a
    /// report of something else (a hang, a limit passed).
    init?(_ file: String, process: String, bundle: String, names: [String] = [], thrown: (Date) -> String? = { _ in nil }) {
        guard let cut = file.firstIndex(of: "\n"),
              let head = Self.json(file[..<cut]), let body = Self.json(file[cut...]),
              head["bundleID"] as? String == bundle, head["bug_type"] as? String == "309",
              (head["platform"] as? NSNumber)?.intValue ?? Self.mac == Self.mac,
              let captured = body["captureTime"] as? String, let when = Self.date(captured) else { return nil }
        self.when = when
        clock = String(captured.prefix(16))
        ran = (body["procLaunch"] as? String).flatMap(Self.date).map { max(0, when.timeIntervalSince($0)) }
        version = Self.plain(head["app_version"], #"[0-9.]+"#) ?? "?"
        build = Self.plain(head["build_version"], #"[0-9.]+"#) ?? "?"
        system = Self.plain(head["os_version"], #"macOS [0-9.]+ \([0-9A-Za-z]+\)"#)
        translated = (body["translated"] as? NSNumber)?.boolValue ?? false

        let exception = body["exception"] as? [String: Any] ?? [:]
        let kinds = ["type", "signal"].compactMap { Self.plain(exception[$0], "[A-Z0-9_]+") }
        type = kinds.isEmpty ? "Unknown" : kinds.joined(separator: ", ")

        let images = (body["usedImages"] as? [[String: Any]] ?? []).map { image in
            (name: Self.plain(image["name"], #"[\w .+-]{1,80}"#).map { Scrub.names(names, in: $0) },
             base: (image["base"] as? NSNumber)?.uint64Value,
             uuid: Self.plain(image["uuid"], "[0-9A-Fa-f-]{36}"),
             arch: Self.plain(image["arch"], "[a-z0-9_]+"))
        }
        let own = images.first { $0.name == process }
        uuid = own?.uuid
        base = own?.base
        arch = own?.arch

        func read(_ frames: Any?) -> [Frame] {
            (frames as? [[String: Any]] ?? []).compactMap { frame in
                guard let at = (frame["imageIndex"] as? NSNumber)?.intValue, images.indices.contains(at),
                      let into = (frame["imageOffset"] as? NSNumber)?.uint64Value else { return nil }
                let image = images[at]
                guard let name = image.name else { return Frame(image: "?", symbol: nil, offset: into, base: nil) }
                if name == process { return Frame(image: name, symbol: nil, offset: into, base: image.base ?? 0) }
                guard let symbol = frame["symbol"] as? String, !symbol.isEmpty else {
                    return Frame(image: name, symbol: nil, offset: into, base: nil)
                }
                return Frame(image: name, symbol: Scrub.symbol(symbol),
                             offset: (frame["symbolLocation"] as? NSNumber)?.uint64Value ?? 0, base: nil)
            }
        }
        let threads = body["threads"] as? [[String: Any]] ?? []
        let faulting = (body["faultingThread"] as? NSNumber)?.intValue
            ?? threads.firstIndex { ($0["triggered"] as? NSNumber)?.boolValue == true } ?? 0
        // For an exception nobody caught, the thread that crashed is the one
        // that gave up on it; where it was thrown says more.
        let thrownAt = read(body["lastExceptionBacktrace"])
        if thrownAt.isEmpty {
            let thread = threads.indices.contains(faulting) ? threads[faulting] : [:]
            frames = read(thread["frames"])
            place = "Thread \(faulting)"
                + (Self.plain(thread["queue"], #"(com\.apple|com\.lunbrowser|search)\.[A-Za-z0-9._-]{1,60}"#).map { ", \($0)" } ?? "")
        } else {
            frames = thrownAt
            place = "Where the exception was thrown"
        }

        // What macOS says of it in words, the exception first. The one
        // Lun wrote down as it went (Links.watchForTrouble) is the same as
        // macOS's own, said once.
        let written = thrown(when)
        var said = [written].compactMap { $0 }
        for (_, lines) in (body["asi"] as? [String: Any] ?? [:]).sorted(by: { $0.key < $1.key }) {
            for line in lines as? [String] ?? [] where line != "abort() called" {
                if written != nil, line.contains("uncaught exception") { continue }
                said.append(line.components(separatedBy: "*** First throw call stack").first ?? line)
            }
        }
        if let kind = exception["subtype"] as? String { said.append(kind) }
        if let end = (body["termination"] as? [String: Any])?["indicator"] as? String { said.append(end) }
        reasons = said.map { Scrub.words($0, names: names) }.filter { !$0.isEmpty }
        reasons = Array(reasons.prefix(4))
    }

    /// The Mac, in a report's `platform`; 7 is the iPhone simulator.
    private static let mac = 1

    private static func json(_ text: Substring) -> [String: Any]? {
        (try? JSONSerialization.jsonObject(with: Data(text.utf8))) as? [String: Any]
    }

    /// The value when all of it is what such a value looks like, and
    /// nothing when it isn't.
    private static func plain(_ value: Any?, _ pattern: String) -> String? {
        guard let text = value as? String, text.range(of: "^(\(pattern))$", options: .regularExpression) != nil else { return nil }
        return text
    }

    /// "2026-12-27 13:45:03.1234 +0100".
    static func date(_ text: String) -> Date? {
        let reader = DateFormatter()
        reader.locale = Locale(identifier: "en_US_POSIX")
        for format in ["yyyy-MM-dd HH:mm:ss.SSSS Z", "yyyy-MM-dd HH:mm:ss Z"] {
            reader.dateFormat = format
            if let date = reader.date(from: text) { return date }
        }
        return nil
    }

    // MARK: - the text

    /// The report a person reads and may send, with as many of the frames
    /// as leave room for it to go whole (Report.fits).
    func report(chip: String) -> Report {
        var report = report(chip: chip, frames: 32)
        for count in stride(from: 30, through: 4, by: -2) where !report.fits {
            report = self.report(chip: chip, frames: count)
        }
        return report
    }

    private func report(chip: String, frames most: Int) -> Report {
        Report(title: "Crash Report",
               line: "This is all of it, and nothing has been sent. It leaves out web addresses, files and your name. An issue on GitHub can be read by everyone.",
               subject: "Lun \(version) closed unexpectedly (\(type.components(separatedBy: ",")[0]))",
               ask: "What were you doing?",
               facts: facts(chip: chip, frames: most))
    }

    func facts(chip: String, frames most: Int) -> String {
        var lines = ["Lun \(version), build \(build)"]
        if let system { lines.append(system) }
        lines.append(chip)
        lines.append("Closed \(clock)" + (ran.map { ", \(Self.said($0)) after it opened" } ?? ""))
        lines += ["", type] + reasons
        lines += ["", place]
        for (number, frame) in frames.prefix(most).enumerated() {
            lines.append("\(number) \(frame.image) " + Self.said(frame))
        }
        if let uuid, let base {
            lines += ["", "Lun \(arch ?? "?") \(uuid) at \(Self.hex(base))"]
        }
        return lines.joined(separator: "\n")
    }

    private static func said(_ frame: Frame) -> String {
        if let base = frame.base { return "\(hex(base &+ frame.offset)) \(hex(base)) + \(frame.offset)" }
        return "\(frame.symbol.map { "\($0) " } ?? "")+ \(frame.offset)"
    }

    private static func hex(_ value: UInt64) -> String { "0x" + String(value, radix: 16) }

    static func said(_ time: TimeInterval) -> String {
        func count(_ number: Int, _ unit: String) -> String { "\(number) \(unit)\(number == 1 ? "" : "s")" }
        let seconds = Int(time.rounded())
        if seconds < 120 { return count(seconds, "second") }
        if seconds < 7200 { return count(seconds / 60, "minute") }
        if seconds < 172_800 { return count(seconds / 3600, "hour") }
        return count(seconds / 86_400, "day")
    }
}

/// Words written by code that had a page's or a person's things in its
/// hands, made fit to send: what looks like an address, a path, a name or
/// something quoted goes, and rather too much than too little.
enum Scrub {
    static let longest = 240

    static func words(_ text: String, names: [String] = []) -> String {
        var text = text.components(separatedBy: .whitespacesAndNewlines).filter { !$0.isEmpty }.joined(separator: " ")
        // An error's own list of what it was about, to the end.
        if let list = text.range(of: "UserInfo=") { text = text[..<list.lowerBound] + "UserInfo=…" }
        for (pattern, stand) in patterns { text = swap(pattern, for: stand, in: text) }
        // Braces: a range, {0, 12}, says something; anything else is what
        // was in the thing.
        text = swap(#"\{(?![0-9.,\s-]*\})[^{}]*(\}|$)"#, for: "{…}", in: text)
        text = text.split(separator: " ").map { hidden($0) ?? String($0) }.joined(separator: " ")
        text = Self.names(names, in: text)
        return text.count > longest ? String(text.prefix(longest)) + "…" : text
    }

    /// In this order: an address inside a quotation goes with it.
    private static let patterns: [(String, String)] = [
        // Quoted, with double quotes of either kind; one left open, to the end.
        (#""(\\.|[^"\\])*("|$)"#, "“…”"),
        (#"“[^”]*(”|$)"#, "“…”"),
        // In single quotes too, but for one word of code: a method, a key.
        (#"(?<![\w'])'(?![\w.:+\[\]-]+')[^']*('|$)"#, "‘…’"),
        // What a dictionary was handed: "object cannot be nil (key: …)".
        (#"\(key: [^)]*(\)|$)"#, "(key: …)"),
        // A path from one of the Mac's folders can have spaces in it: to the
        // next quote or bracket.
        (#"~?/(Users|Volumes|private|var|tmp|home|Network|Library|Applications|System)\b[^'")\]]*"#, "<path> "),
        (#"\b[A-Za-z][A-Za-z0-9+.-]*://\S*"#, "<address>"),
        (#"\b(data|javascript):[^\s:].*"#, "<address>"),
        (#"\b(mailto|blob|file|about|tel|sms|view-source|x-apple[\w.-]*):[^\s:]\S*"#, "<address>"),
        (#"[^\s@<>(]+@[^\s@<>)]+"#, "<address>"),
        (#"\b[0-9A-Fa-f]{8}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{12}\b"#, "<id>"),
        (#"\b[0-9]{1,3}(\.[0-9]{1,3}){3}\b"#, "<address>"),
        (#"(?<![\w:])(?=[0-9A-Fa-f:]*[0-9])[0-9A-Fa-f]{0,4}(:[0-9A-Fa-f]{0,4}){3,7}(?![\w:])"#, "<address>"),
        // A long number, but for "not found", which is one.
        (#"(?<![\w.])(?!9223372036854775807\b|18446744073709551615\b)[0-9]{9,}\b"#, "<number>"),
    ]

    private static func swap(_ pattern: String, for stand: String, in text: String) -> String {
        text.replacingOccurrences(of: pattern, with: stand, options: .regularExpression)
    }

    /// A word with a site's name or a path in it. Code has dots and slashes
    /// too: a type in its module (Search.Browser), Apple's own labels
    /// (com.apple.main-thread), the line of Lun's a check failed on
    /// (Search/Tab.swift:12) and macOS's name for that (Trace/BPT trap) stay.
    private static func hidden(_ word: Substring) -> String? {
        let bare = word.trimmingCharacters(in: CharacterSet.alphanumerics.inverted)
        if word.contains("/"), !word.contains("<path>"), !word.contains("<address>") {
            return bare.range(of: #"^(\w+/\w+\.swift(:[0-9]+)?|Trace/BPT)$"#, options: .regularExpression) == nil ? "<path>" : nil
        }
        guard let host = word.range(of: #"[\p{L}\p{N}_-]+(\.[\p{L}\p{N}_-]+)*\.[\p{L}][\p{L}\p{N}-]+"#, options: .regularExpression) else { return nil }
        let name = word[host], last = name.split(separator: ".").last ?? ""
        if name.hasPrefix("com.apple.") || name.hasPrefix("com.lunbrowser.") { return nil }
        if ["swift", "mm", "cpp", "dylib"].contains(last) { return nil }
        if last.first?.isUppercase == true, last.contains(where: \.isLowercase) { return nil }
        return word.replacingCharacters(in: host, with: "<address>")
    }

    /// The names of the person and of the Mac, wherever they stand.
    static func names(_ names: [String], in text: String) -> String {
        names.sorted { $0.count > $1.count }.reduce(text) { text, name in
            guard name.count > 2 else { return text }
            return text.replacingOccurrences(of: #"(?<![\p{L}\p{N}])\#(NSRegularExpression.escapedPattern(for: name))(?![\p{L}\p{N}])"#,
                                             with: "<name>", options: [.regularExpression, .caseInsensitive])
        }
    }

    /// A method's or a function's name, which Swift can make a page long.
    static func symbol(_ name: String) -> String {
        let line = name.components(separatedBy: .newlines).joined(separator: " ")
        return line.count > 90 ? String(line.prefix(90)) + "…" : line
    }
}

/// Finding a crash to offer.
enum Crashes {
    /// Where macOS keeps this account's reports. No permission is asked to
    /// read there: it is none of the folders macOS guards. A test run never
    /// looks at the real ones, only in a folder it was given (SEARCH_REPORTS).
    static let folder: URL? = {
        if Store.testing { return ProcessInfo.processInfo.environment["SEARCH_REPORTS"].map { URL(fileURLWithPath: $0, isDirectory: true) } }
        return FileManager.default.urls(for: .libraryDirectory, in: .userDomainMask).first?
            .appendingPathComponent("Logs/DiagnosticReports", isDirectory: true)
    }()

    /// The newest crash of `process` after `since`, or nil. By name first:
    /// the folder holds every app's, and only Lun's own are opened. macOS
    /// moves those it has dealt with into Retired.
    static func newest(in folder: URL, since: Date, process: String, bundle: String, names: [String] = [],
                       log: URL? = nil) -> CrashReport? {
        let files = ["", "Retired"].flatMap { place -> [URL] in
            let there = place.isEmpty ? folder : folder.appendingPathComponent(place, isDirectory: true)
            return (try? FileManager.default.contentsOfDirectory(atPath: there.path))?
                .filter { named($0, process) }.map { there.appendingPathComponent($0) } ?? []
        }
        // The name has the time in it: the newest first. A few at most, as
        // Lun for iPhone's can stand among them on a developer's Mac.
        for file in files.sorted(by: { $0.lastPathComponent > $1.lastPathComponent }).prefix(12) {
            let size = (try? file.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0
            guard size > 0, size < 8_000_000, let data = try? Data(contentsOf: file),
                  let report = CrashReport(String(decoding: data, as: UTF8.self), process: process, bundle: bundle, names: names,
                                           thrown: { when in log.flatMap { thrown(in: $0, at: when) } }) else { continue }
            return report.when > since ? report : nil
        }
        return nil
    }

    /// "Lun-2026-12-27-134503.ips", and with ".000" when there were two in
    /// a second. Not "Lun Helper-…", nor "ExcUserFault_Lun-…", which is no crash.
    static func named(_ file: String, _ process: String) -> Bool {
        file.hasPrefix(process + "-") && file.hasSuffix(".ips")
            && file.dropFirst(process.count + 1).first?.isNumber == true
    }

    /// The exception Lun wrote down as it went (Links.watchForTrouble),
    /// when it is from the same moment: its name and reason.
    static func thrown(in log: URL, at when: Date) -> String? {
        guard let handle = try? FileHandle(forReadingFrom: log) else { return nil }
        defer { try? handle.close() }
        // The end of it: the file is never cut.
        let end = (try? handle.seekToEnd()) ?? 0
        try? handle.seek(toOffset: end > 131_072 ? end - 131_072 : 0)
        return thrown(inText: String(decoding: (try? handle.readToEnd()) ?? Data(), as: UTF8.self), at: when)
    }

    static func thrown(inText text: String, at when: Date) -> String? {
        let reader = DateFormatter()
        reader.locale = Locale(identifier: "en_US_POSIX")
        reader.dateFormat = "yyyy-MM-dd HH:mm:ss Z"
        var found: String?
        var taking = false
        for line in text.components(separatedBy: "\n") {
            if let dash = line.range(of: " — "), let date = reader.date(from: String(line[..<dash.lowerBound])) {
                taking = abs(date.timeIntervalSince(when)) <= 10
                if taking { found = String(line[dash.upperBound...]) }
            } else if taking {
                // A reason can run over several lines; the stack begins with
                // its first frame.
                if line.isEmpty || line.range(of: #"^[0-9]+\s+\S+\s+0x"#, options: .regularExpression) != nil {
                    taking = false
                } else {
                    found = (found ?? "") + " " + line
                }
            }
        }
        return found
    }
}
