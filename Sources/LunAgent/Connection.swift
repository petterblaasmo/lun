import Darwin
import Foundation

/// Why a request came back with nothing done, as Lun or this program says
/// it: a code an agent can act on, the words, and what to do about it.
struct Refusal: Error {
    let code: String
    let message: String
    let hint: String

    init(_ code: String, _ message: String, _ hint: String = "") {
        self.code = code
        self.message = message
        self.hint = hint
    }

    /// From an answer's `error`, which Lun writes as {code, message, hint}.
    init(_ error: Any, otherwise code: String) {
        guard let error = error as? [String: Any] else {
            self.init(code, String(describing: error))
            return
        }
        self.init(error["code"] as? String ?? code, error["message"] as? String ?? "", error["hint"] as? String ?? "")
    }

    var said: [String: Any] {
        var out: [String: Any] = ["code": code, "message": message]
        if !hint.isEmpty { out["hint"] = hint }
        return ["error": out]
    }
}

/// The client called the request off: it is owed no answer.
struct Cancelled: Error {}

/// Where this program and Lun's app agree things are.
enum LunVersion {
    /// The app this program came in, by the place it runs from:
    /// Lun.app/Contents/Helpers/lun.
    static var contents: URL? {
        guard let executable = Bundle.main.executableURL?.resolvingSymlinksInPath() else { return nil }
        let contents = executable.deletingLastPathComponent().deletingLastPathComponent()
        return contents.lastPathComponent == "Contents" ? contents : nil
    }

    /// The app itself, Lun.app, when this program is inside one.
    static var app: URL? { contents?.deletingLastPathComponent() }

    /// The app's identifier, as its Info.plist gives it.
    static var bundleID: String? {
        guard let plist = contents?.appendingPathComponent("Info.plist") else { return nil }
        return NSDictionary(contentsOf: plist)?["CFBundleIdentifier"] as? String
    }

    /// The app's version, or "dev" for a build that isn't inside one.
    static var current: String {
        guard let plist = contents?.appendingPathComponent("Info.plist"),
              let info = NSDictionary(contentsOf: plist),
              let version = info["CFBundleShortVersionString"] as? String else { return "dev" }
        return version
    }

    /// This program's own path, as an agent's settings should name it.
    static var helperPath: String {
        Bundle.main.executableURL?.resolvingSymlinksInPath().path ?? "/Applications/Lun.app/Contents/Helpers/lun"
    }
}

/// One connection to Lun, opened when first needed, and the question it
/// puts to the person. One request at a time, as an agent's tool calls come.
final class LunConnection {
    /// How long a call waits for the person to answer the question in the window.
    static let asking: TimeInterval = 120

    let path: String
    /// A test world's name, or nil for the Lun you use.
    let world: String?
    /// The folder a Lun was opened on with --user-data-dir, or nil.
    let dataFolder: String?
    /// The name the window's question gives the agent.
    var client = "A coding agent"

    private var fd: Int32 = -1
    private var buffer = Data()
    /// How much of it is known to have no end of a line.
    private var looked = 0
    private var counter = 0
    /// The hello whose answer hasn't come: the person hasn't answered yet.
    private var asking: Int?
    /// A pipe a byte is put in to end the wait for an answer (interrupt).
    private var wake: [Int32] = [-1, -1]

    init(world: String?, dataFolder: String? = nil) {
        self.world = world
        self.dataFolder = dataFolder
        path = AgentSocketPlace.socket(for: dataFolder ?? Self.folder(world: world))
        if pipe(&wake) == 0 { for end in wake { _ = fcntl(end, F_SETFL, O_NONBLOCK) } }
    }

    /// Ends the wait for an answer now under way, from another thread.
    func interrupt() {
        var byte: UInt8 = 1
        _ = write(wake[1], &byte, 1)
    }

    /// A new call: what was meant for the one before is gone.
    func uninterrupted() {
        var bytes = [UInt8](repeating: 0, count: 64)
        while Darwin.read(wake[0], &bytes, bytes.count) > 0 {}
    }

    var connected: Bool { fd >= 0 }

    /// Lun's folder: its own, or a test world's, named as Store.world names it.
    static func folder(world: String?) -> String {
        let support = NSHomeDirectory() + "/Library/Application Support"
        guard let world, !world.isEmpty else { return support + "/Lun" }
        let name = String(world.lowercased().unicodeScalars.filter {
            $0.isASCII && (CharacterSet.alphanumerics.contains($0) || $0 == "-")
        }.map(Character.init))
        return support + "/Lun (\(name.isEmpty || name == "1" ? "test" : name))"
    }

    /// The socket, and its folder, are this user's and nothing else: a
    /// socket, not a link, in a folder only this user can open. Anything
    /// else could be some other program standing in for Lun.
    static func yours(_ path: String) -> Bool {
        var socketInfo = stat()
        var roomInfo = stat()
        guard lstat(path, &socketInfo) == 0,
              lstat((path as NSString).deletingLastPathComponent, &roomInfo) == 0 else { return false }
        return socketInfo.st_mode & S_IFMT == S_IFSOCK && socketInfo.st_uid == getuid()
            && roomInfo.st_mode & S_IFMT == S_IFDIR && roomInfo.st_uid == getuid()
            && roomInfo.st_mode & 0o077 == 0
    }

    // MARK: connecting

    func connect() throws {
        var info = stat()
        if lstat(path, &info) == 0, !Self.yours(path) {
            throw Refusal("not_search", "The socket isn't one Lun made for this user",
                          "Don't use it. Turning the setting off and on again in Lun makes it afresh.")
        }
        let notListening = Refusal("not_listening", "Lun isn't open for coding agents",
                                   "Ask the person to turn on Settings › General › Coding agents › “Let coding agents use Lun”.")
        if stat(path, &info) != 0, let dataFolder {
            // Which Lun has that folder isn't something to guess at: the
            // person opens it themselves.
            throw Refusal("not_listening", "No Lun with \(dataFolder) is open for coding agents",
                          "Ask the person to open Lun with --user-data-dir \(dataFolder) and turn on Settings › General › Coding agents › “Let coding agents use Lun”.")
        }
        if stat(path, &info) != 0 {
            guard let app = LunVersion.app, let id = LunVersion.bundleID else { throw notListening }
            if LunLauncher.running(world: world, bundleID: id) {
                // Opened a moment ago, by this call's predecessor or by you:
                // waited for, not opened again.
                guard LunLauncher.starting(world: world, bundleID: id), LunLauncher.wait(for: path, world: world) else { throw notListening }
            } else if !LunLauncher.claim(world: world) {
                // Another agent's helper is opening it this moment.
                guard LunLauncher.wait(for: path, world: world) else { throw notListening }
            } else if !LunLauncher.open(app, world: world, socket: path) {
                // No Lun running at all: this one opened in the background.
                throw Refusal("not_listening", "Lun opened, but isn't open for coding agents",
                              "Ask the person to turn on Settings › General › Coding agents › “Let coding agents use Lun”.")
            }
        }
        let s = Darwin.socket(AF_UNIX, SOCK_STREAM, 0)
        guard s >= 0 else { throw notListening }
        var address = sockaddr_un()
        address.sun_family = sa_family_t(AF_UNIX)
        let bytes = Array(path.utf8)
        guard bytes.count < MemoryLayout.size(ofValue: address.sun_path) else {
            close(s)
            throw Refusal("not_listening", "Lun's socket is at a path too long to reach", path)
        }
        withUnsafeMutableBytes(of: &address.sun_path) { $0.copyBytes(from: bytes) }
        address.sun_len = UInt8(MemoryLayout<sockaddr_un>.size)
        let reached = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                Darwin.connect(s, $0, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
        guard reached == 0 else {
            let why = errno
            close(s)
            // A sandbox says no as "not permitted" (Codex's own, unless it
            // lets the command reach the network); a Lun that isn't there
            // as "refused" or "no such file".
            if why == EPERM || why == EACCES {
                throw Refusal("sandboxed", "Something kept this program from reaching Lun, most likely the sandbox it runs in",
                              "Run it outside the sandbox, or let the sandbox reach local sockets (in Codex: sandbox_workspace_write.network_access = true).")
            }
            throw Refusal("not_listening", "Lun isn't open for coding agents", "Is Lun running?")
        }
        var quietly: Int32 = 1
        setsockopt(s, SOL_SOCKET, SO_NOSIGPIPE, &quietly, socklen_t(MemoryLayout<Int32>.size))
        // Lun turns a connection away at once (another agent, or just told
        // no): read that before saying anything, or the hello would meet a
        // closed socket and the reason would be lost.
        if Self.readable(s, within: 0.3) {
            let early = Self.receive(from: s) ?? Data()
            close(s)
            let first = early.split(separator: UInt8(ascii: "\n"), maxSplits: 1, omittingEmptySubsequences: false).first
            let said = first.flatMap { try? JSONSerialization.jsonObject(with: Data($0)) as? [String: Any] }
            let error = said?["error"] as? [String: Any] ?? [:]
            throw Refusal(error["code"] as? String ?? "stopped", error["message"] as? String ?? "Lun closed the connection",
                          error["hint"] as? String ?? "")
        }
        fd = s
        buffer = Data()
        looked = 0
        asking = try send(["do": "hello", "client": client, "project": Self.project()])
    }

    /// The folder the agent works in, up to its repository's top, so agents
    /// of one project start in the same space of yours; none for one started
    /// in no folder of its own (a desktop app's is / or the home folder).
    static func project(_ folder: String = FileManager.default.currentDirectoryPath) -> String {
        let home = NSHomeDirectory()
        guard folder != "/", folder != home else { return "" }
        var at = folder
        while at != "/", at != home, !at.isEmpty {
            if FileManager.default.fileExists(atPath: at + "/.git") { return at }
            at = (at as NSString).deletingLastPathComponent
        }
        return folder
    }

    func drop() {
        if fd >= 0 { close(fd) }
        fd = -1
        asking = nil
        buffer = Data()
        looked = 0
    }

    // MARK: reading and writing

    @discardableResult
    private func send(_ request: [String: Any]) throws -> Int {
        counter += 1
        var request = request
        request["n"] = counter
        guard JSONSerialization.isValidJSONObject(request),
              var line = try? JSONSerialization.data(withJSONObject: request, options: [.withoutEscapingSlashes]) else {
            throw Refusal("bad_arguments", "The arguments couldn't be written as JSON")
        }
        line.append(UInt8(ascii: "\n"))
        let written = line.withUnsafeBytes { raw -> Bool in
            var offset = 0
            while offset < raw.count {
                let count = Darwin.send(fd, raw.baseAddress! + offset, raw.count - offset, 0)
                if count < 0 {
                    if errno == EINTR { continue }
                    return false
                }
                offset += count
            }
            return true
        }
        guard written else {
            drop()
            throw Refusal("stopped", "The connection to Lun is gone", "Call again to ask once more.")
        }
        return counter
    }

    /// Whether `fd` has something to read (or has closed) within `seconds`.
    private static func readable(_ fd: Int32, within seconds: TimeInterval) -> Bool {
        var entry = pollfd(fd: fd, events: Int16(POLLIN), revents: 0)
        let deadline = Date().addingTimeInterval(seconds)
        while true {
            let left = max(0, deadline.timeIntervalSinceNow)
            let ready = poll(&entry, 1, Int32(min(left * 1000, Double(Int32.max))))
            if ready < 0, errno == EINTR { continue }
            return ready > 0
        }
    }

    /// What is there to read: empty when the other end closed, nil on an error.
    private static func receive(from fd: Int32) -> Data? {
        var chunk = [UInt8](repeating: 0, count: 1 << 20)
        while true {
            let count = recv(fd, &chunk, chunk.count, 0)
            if count < 0, errno == EINTR { continue }
            return count < 0 ? nil : Data(chunk.prefix(count))
        }
    }

    /// The next whole line in what has come, taken out of it.
    private func line() -> Data? {
        // Only what came since the last look: a PDF of 20 MB comes in
        // thousands of pieces, and looked through from its start at each one
        // took over a minute (#1414).
        guard let end = buffer[buffer.index(buffer.startIndex, offsetBy: looked)...].firstIndex(of: UInt8(ascii: "\n")) else {
            looked = buffer.count
            return nil
        }
        looked = 0
        let line = buffer[buffer.startIndex..<end]
        buffer = Data(buffer[buffer.index(after: end)...])
        return Data(line)
    }

    /// The answer to request n, or nil if it hasn't come in time.
    private func receive(_ n: Int, patience: TimeInterval) throws -> [String: Any]? {
        let deadline = Date().addingTimeInterval(patience)
        while true {
            while let line = line() {
                guard let answer = try? JSONSerialization.jsonObject(with: line) as? [String: Any] else { continue }
                // An answer with no number is Lun refusing the connection.
                let number = answer["n"]
                if number == nil || number is NSNull || (number as? NSNumber)?.intValue == n { return answer }
            }
            let left = deadline.timeIntervalSinceNow
            guard left > 0, try answered(within: left) else { return nil }
            let chunk = Self.receive(from: fd) ?? Data()
            if chunk.isEmpty {
                drop()
                throw Refusal("stopped",
                              "Lun ended the connection: the person pressed Stop, said no, or turned the setting off",
                              "Don't ask again unless the person says so.")
            }
            buffer.append(chunk)
        }
    }

    /// Whether Lun said something within `seconds`; thrown out of it by an
    /// interrupt.
    private func answered(within seconds: TimeInterval) throws -> Bool {
        let deadline = Date().addingTimeInterval(seconds)
        while true {
            var entries = [pollfd(fd: fd, events: Int16(POLLIN), revents: 0), pollfd(fd: wake[0], events: Int16(POLLIN), revents: 0)]
            let left = max(0, deadline.timeIntervalSinceNow)
            let ready = poll(&entries, nfds_t(entries.count), Int32(min(left * 1000, Double(Int32.max))))
            if ready < 0, errno == EINTR { continue }
            if ready > 0, entries[1].revents != 0 {
                uninterrupted()
                throw Cancelled()
            }
            return ready > 0
        }
    }

    private func waitForAnswer() throws {
        guard let asked = asking else { return }
        guard let answer = try receive(asked, patience: Self.asking) else {
            throw Refusal("waiting_for_person", "Lun is still asking the person whether you may use it",
                          "Tell the person to look at Lun's window, then call again.")
        }
        asking = nil
        if let error = answer["error"] {
            drop()
            throw Refusal(error, otherwise: "not_allowed")
        }
    }

    /// Whether Lun let this connection go while nothing was asked (it says
    /// "idle", then closes): then the next request connects afresh, rather
    /// than taking it for Stop.
    private func letGo() -> Bool {
        guard fd >= 0, asking == nil, Self.readable(fd, within: 0) else { return false }
        buffer.append(Self.receive(from: fd) ?? Data())
        // Closed with nothing said is Stop, or the setting turned off: that
        // is for the next request to hear.
        let said = String(decoding: buffer, as: UTF8.self)
        return said.contains(#""code":"idle""#) || said.contains(#""code": "idle""#)
    }

    /// One of Lun's verbs, and its answer, connecting (and asking the
    /// person) first if this is the first.
    func ask(_ request: [String: Any], patience: TimeInterval = 60) throws -> [String: Any] {
        if letGo() { drop() }
        if fd < 0 { try connect() }
        try waitForAnswer()
        let n = try send(request)
        let came: [String: Any]?
        do {
            came = try receive(n, patience: patience)
        } catch let cancelled as Cancelled {
            // Lun takes down what it waits for, and is ready for the next.
            _ = try? send(["do": "cancel", "of": n])
            throw cancelled
        }
        guard var answer = came else {
            throw Refusal("no_answer", "\(request["do"] as? String ?? "") got no answer within \(Int(patience)) s")
        }
        answer.removeValue(forKey: "n")
        if let error = answer["error"] { throw Refusal(error, otherwise: "search") }
        return answer
    }
}
