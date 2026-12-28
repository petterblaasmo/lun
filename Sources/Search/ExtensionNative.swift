import Foundation
import OSLog
import WebKit

// Chrome's native messaging, for the extensions that talk to an app on this
// Mac — a password manager unlocking with its desktop app, a clipper handing
// a page to a notes app.
//
// Those apps register with Chrome by leaving a small JSON file in Chrome's
// NativeMessagingHosts folder: a name, the program to run, and which
// extensions may run it. Search reads the same files, runs the same program
// with the same argument, and speaks the same protocol — each message a
// four-byte length and a line of JSON, over the program's stdin and stdout.
// A host that lists the extension's id among its allowed origins is run;
// any other is not. Some hosts also check which browser is calling and may
// refuse one they don't know; that is theirs to decide.

@available(macOS 15.4, *)
enum ExtensionNative {
    /// Why an app's connection ended (#1122: iCloud Passwords' helper went
    /// after a couple of minutes): the host's name and how, never a message.
    /// `log show --predicate 'subsystem == "com.lunbrowser.lun" AND
    /// category == "ExtensionNative"' --info --last 1h`
    static let log = Logger(subsystem: "com.lunbrowser.lun", category: "ExtensionNative")

    /// "0.21 s": how long after its host started a connection ended. The
    /// moment matters (a port gone a fifth of a second in is the extension's
    /// side going, not the app's), so not rounded to whole seconds.
    static func since(_ start: Date, _ now: Date = Date()) -> String {
        String(format: "%.2f s", now.timeIntervalSince(start))
    }

    /// When each extension's page last lost its web process, and why. An
    /// extension's pages and its worker share one process: a page that
    /// crashes takes the worker's ports to apps down with it, and those
    /// hosts are stopped as the ports go. Kept so the log can say so (a
    /// 1Password page that "kept crashing" left only a closed connection
    /// in its app's log).
    @MainActor static var processEnds: [String: (at: Date, why: String)] = [:]

    /// An extension's page has lost its process (see Dialogs.pageProcessEnded).
    @MainActor
    static func processEnded(of extensionID: String, _ why: String) {
        processEnds[extensionID] = (Date(), why)
        let held = Live.pipes.values.filter { $0.extensionID == extensionID }.count
        log.notice("An extension's process ended (\(why, privacy: .public)) with \(held, privacy: .public) port(s) to apps open: they go with it")
    }

    /// Why an extension let go of a port, as far as Search can tell.
    @MainActor
    static func letGoReason(of extensionID: String, _ now: Date = Date()) -> String {
        if let end = processEnds[extensionID], abs(now.timeIntervalSince(end.at)) < 3 {
            return "its process had just ended (\(end.why))"
        }
        return "its page or worker closed the port, reloaded or went"
    }

    struct Refused: LocalizedError {
        let why: String
        var errorDescription: String? { why }
    }

    /// Where Chromium browsers look, per user and for the whole Mac.
    private static var folders: [URL] {
        let home = FileManager.default.homeDirectoryForCurrentUser
        let support = home.appendingPathComponent("Library/Application Support")
        // A probe's world reads its own folder first, so a test can run a
        // host of its own without leaving a file in a browser's folder.
        let probe = Store.testing ? [Store.folder.appendingPathComponent("NativeMessagingHosts")] : []
        return probe + [
            support.appendingPathComponent("Google/Chrome/NativeMessagingHosts"),
            support.appendingPathComponent("Chromium/NativeMessagingHosts"),
            support.appendingPathComponent("Microsoft Edge/NativeMessagingHosts"),
            support.appendingPathComponent("BraveSoftware/Brave-Browser/NativeMessagingHosts"),
            support.appendingPathComponent("Arc/User Data/NativeMessagingHosts"),
            URL(fileURLWithPath: "/Library/Google/Chrome/NativeMessagingHosts"),
            URL(fileURLWithPath: "/Library/Application Support/Chromium/NativeMessagingHosts"),
            URL(fileURLWithPath: "/Library/Microsoft/Edge/NativeMessagingHosts"),
            // Read last: a host of the same name that Chrome or the system knows comes first.
            support.appendingPathComponent("Vivaldi/NativeMessagingHosts"),
            support.appendingPathComponent("com.operasoftware.Opera/NativeMessagingHosts"),
            // An app writes its file only into the folders of browsers it
            // finds on the Mac: Bitwarden's desktop app (#1639) into these
            // too, so someone with only a Canary or Helium had no host here.
            support.appendingPathComponent("Google/Chrome Beta/NativeMessagingHosts"),
            support.appendingPathComponent("Google/Chrome Dev/NativeMessagingHosts"),
            support.appendingPathComponent("Google/Chrome Canary/NativeMessagingHosts"),
            support.appendingPathComponent("Microsoft Edge Beta/NativeMessagingHosts"),
            support.appendingPathComponent("Microsoft Edge Dev/NativeMessagingHosts"),
            support.appendingPathComponent("Microsoft Edge Canary/NativeMessagingHosts"),
            support.appendingPathComponent("BraveSoftware/Brave-Browser-Beta/NativeMessagingHosts"),
            support.appendingPathComponent("BraveSoftware/Brave-Browser-Nightly/NativeMessagingHosts"),
            support.appendingPathComponent("net.imput.helium/NativeMessagingHosts"),
            support.appendingPathComponent("Arbalete/NativeMessagingHosts"),
            support.appendingPathComponent("Arbalete Dev/NativeMessagingHosts"),
        ]
    }

    /// Apps just looked for in vain, by extension and name, with what was
    /// said. Looking reads some twenty folders, and an extension stuck in a
    /// loop asks tens of thousands of times: that took every core Lun could
    /// get. For a second only, so an app set up meanwhile is soon found.
    final class Misses: @unchecked Sendable {
        static let kept: TimeInterval = 1, most = 100
        private let lock = NSLock()
        private var said: [String: (why: String, at: TimeInterval)] = [:]

        func why(_ key: String, at now: TimeInterval) -> String? {
            lock.withLock { said[key].flatMap { now - $0.at < Self.kept ? $0.why : nil } }
        }

        func add(_ key: String, _ why: String, at now: TimeInterval) {
            lock.withLock {
                // Names without end are a loop as well: never more than so many.
                if said[key] == nil, said.count >= Self.most { said = [:] }
                said[key] = (why, now)
            }
        }
    }
    private static let misses = Misses()

    /// The program for `name`, if one is registered and lets this extension in.
    private static func host(_ name: String, for extensionID: String) throws -> URL {
        let key = extensionID + "/" + name, now = ProcessInfo.processInfo.systemUptime
        if let why = misses.why(key, at: now) { throw Refused(why: why) }
        do { return try find(name, for: extensionID) } catch let refused as Refused {
            misses.add(key, refused.why, at: now)
            throw refused
        }
    }

    private static func find(_ name: String, for extensionID: String) throws -> URL {
        guard name.range(of: #"^[a-z0-9_]+(\.[a-z0-9_]+)*$"#, options: .regularExpression) != nil else {
            throw Refused(why: "Invalid native messaging host name")
        }
        let origin = "chrome-extension://\(extensionID)/"
        for folder in folders {
            let file = folder.appendingPathComponent(name + ".json")
            guard let data = try? Data(contentsOf: file),
                  let manifest = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let path = manifest["path"] as? String
            else { continue }
            let allowed = manifest["allowed_origins"] as? [String] ?? []
            guard allowed.contains(origin) else {
                throw Refused(why: "Access to the specified native messaging host is forbidden.")
            }
            let program = path.hasPrefix("/") ? URL(fileURLWithPath: path) : folder.appendingPathComponent(path)
            guard FileManager.default.isExecutableFile(atPath: program.path) else {
                throw Refused(why: "Specified native messaging host not found.")
            }
            return program
        }
        throw Refused(why: "Specified native messaging host not found.")
    }

    /// `runtime.sendNativeMessage`: run, send one, read one, stop.
    static func send(_ message: Any, to name: String, from extensionID: String) async throws -> Any? {
        let program = try host(name, for: extensionID)
        // By its pid only, as in Chrome: a one-shot host is often there to
        // start a program for the user (a player, an editor), which must
        // outlive the answer.
        let pipe = HostPipe(program: program, origin: "chrome-extension://\(extensionID)/", wholeGroup: false)
        try pipe.start()
        defer { pipe.stop() }
        return try await pipe.request(message)
    }

    /// Each extension's hosts that have been turning it away (HostRest), by
    /// "extension id / host name".
    @MainActor static var rests: [String: HostRest] = [:]

    /// `runtime.connectNative`: run, and keep the two talking until either
    /// end lets go.
    @MainActor
    static func connect(_ port: WKWebExtension.MessagePort, from extensionID: String, scope: String, now: Date = Date()) throws {
        guard let name = port.applicationIdentifier else { throw Refused(why: "No host named") }
        let program = try host(name, for: extensionID)
        let key = "\(scope)/\(name)"
        // Resting: answered as a host that has exited, which is what the
        // extension would have heard a moment later, without a process.
        if let rest = rests[key], !rest.open(at: now) { throw Refused(why: "Native host has exited.") }
        // A new port is often a worker starting over; the one before may
        // have left its host behind.
        stopOrphans()
        let pipe = HostPipe(program: program, origin: "chrome-extension://\(extensionID)/")
        pipe.name = name
        let started = Date()
        log.notice("Host \(name, privacy: .public) started for a port")
        // Whether the host said anything, for its rest (HostRest).
        nonisolated(unsafe) var said = false
        pipe.onTerminated = { note in
            log.notice("Host \(name, privacy: .public) ended: \(note, privacy: .public), \(since(started), privacy: .public) after it started")
            DispatchQueue.main.async {
                let now = Date()
                var rest = rests[key] ?? HostRest()
                if rest.ended(after: now.timeIntervalSince(started), said: said, at: now) {
                    let left = Int(rest.left(at: now) ?? 0)
                    log.notice("Host \(name, privacy: .public) turned the extension away \(HostRest.tries, privacy: .public) times in a row: not started again for \(left, privacy: .public) s")
                }
                rests[key] = rest
            }
        }
        pipe.onMessage = { message in
            DispatchQueue.main.async {
                said = true
                port.sendMessage(message, completionHandler: nil)
            }
        }
        pipe.onExit = {
            DispatchQueue.main.async { if !port.isDisconnected { port.disconnect() } }
        }
        // Listened to before it runs: a host may answer at once. One that
        // can't run is let go as one that has exited.
        Live.keep(pipe, for: port, of: scope, name: name, started: started)
        do { try pipe.start() } catch { pipe.stop(); throw error }
        var beating: Timer?
        port.messageHandler = { message, _ in
            guard let message else { return }
            // A worker's shim asking whether the port has arrived (see the
            // shim, after its WebSocket): answered here, never passed on.
            if let asked = message as? [String: Any], let word = asked["__searchNative"] {
                // The shim's answer to "alive" (below) is only the worker
                // keeping itself: nothing to say back.
                guard (word as? String) == "here?" else { return }
                Live.pipes[ObjectIdentifier(pipe)]?.worker = true
                port.sendMessage(["__searchNative": "here"], completionHandler: nil)
                // Asked, it is a worker's port, and WebKit unloads a worker
                // that hasn't posted on a port for two minutes: iCloud
                // Passwords then forgets it was paired and asks for a code
                // again. Chrome keeps a worker with a port to an app alive;
                // here a word on the port now and then, heard only by the
                // shim, has the worker answer on it, which is what WebKit
                // counts.
                if beating == nil {
                    beating = Timer.scheduledTimer(withTimeInterval: 25, repeats: true) { timer in
                        guard !port.isDisconnected else { timer.invalidate(); return }
                        port.sendMessage(["__searchNative": "alive"], completionHandler: nil)
                    }
                    // Some slack lets macOS wake for this and others at once:
                    // still far inside the two minutes.
                    beating?.tolerance = 2.5
                }
                return
            }
            do { try pipe.write(message) } catch {
                log.notice("A message to host \(name, privacy: .public) wasn't sent: \(error.localizedDescription, privacy: .public)")
                // Dropped in silence, it left the extension waiting for an
                // answer that never came: the connection ends instead.
                if error is HostPipe.TooLong { port.disconnect(throwing: error); pipe.stop() }
            }
        }
        port.disconnectHandler = { error in
            // Said at the default level, as the host's end is: a port the
            // extension lets go a moment after its host started was only
            // in the info log, and the log seemed to say nothing. Said a
            // moment later: WebKit may tell of the port before it tells of
            // the process that took it down.
            let when = since(started), failed = error != nil
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) {
                log.notice("Port to \(name, privacy: .public) closed by the extension\(failed ? " with an error" : "", privacy: .public): \(letGoReason(of: extensionID), privacy: .public), \(when, privacy: .public) after its host started; its host is stopped")
            }
            beating?.invalidate()
            pipe.stop()
        }
    }

    /// WebKit doesn't always say when a port goes: an extension unloaded —
    /// taken up afresh, turned off, removed — leaves its worker's ports
    /// disconnected without calling their disconnect handlers. Each host
    /// would run on, with any code prompt it had open, until the browser
    /// quit: iCloud Passwords left a helper behind at every restart. So the
    /// hosts of ports that have gone are stopped here; a port still
    /// connected keeps its own.
    @MainActor
    static func stopOrphans() {
        let gone = Live.pipes.values.filter { $0.port.isDisconnected }
        for live in gone {
            log.notice("Stopping host \(live.name, privacy: .public): its port went unannounced (\(letGoReason(of: live.extensionID), privacy: .public)), \(since(live.started), privacy: .public) after it started")
            live.pipe.stop()
        }
    }

    /// A worker's ports go with it, yet WebKit, stopping an idle worker and
    /// starting it again on the next page, neither calls their disconnect
    /// handlers nor always has them read as disconnected: each new worker
    /// of 1Password's opened a host and the last one's ran on, dozens in an
    /// afternoon (#1036). So as an extension's worker starts again, the
    /// hosts its last worker opened are stopped, as Chrome stops a host
    /// whose worker has gone. Only a worker's ports ask "here?" (see the
    /// shim), so its pages' ports are left as they are.
    @MainActor
    static func stopWorkerHosts(of extensionID: String) {
        let last = Live.pipes.values.filter { $0.worker && $0.extensionID == extensionID }
        for live in last {
            log.notice("Stopping host \(live.name, privacy: .public): the extension's worker started again (\(letGoReason(of: extensionID), privacy: .public)), \(since(live.started), privacy: .public) after it started")
            // Its own disconnect handler would log the port as closed by
            // the extension; said above instead. Its keep-alive timer stops
            // itself once the port reads as disconnected.
            live.port.disconnectHandler = nil
            live.pipe.stop()
            if !live.port.isDisconnected { live.port.disconnect() }
        }
    }

    /// Lun is quitting: every host it started, connected or answering a
    /// single message, is stopped now rather than left running with no
    /// browser, as Chrome stops its hosts when it quits (idea 1549).
    static func stopAll() {
        HostPipe.stopAll()
    }

    /// The processes of the hosts connected to an extension, to be weighed
    /// with it (ExtensionCosts).
    @MainActor static func helpers(of extensionID: String) -> [pid_t] {
        Live.pipes.values.filter { $0.extensionID == extensionID }.compactMap(\.pipe.pid)
    }

    /// Hosts that are connected, held until they end.
    private enum Live {
        nonisolated(unsafe) static var pipes: [ObjectIdentifier: (pipe: HostPipe, port: WKWebExtension.MessagePort, extensionID: String, worker: Bool, name: String, started: Date)] = [:]
        static func keep(_ pipe: HostPipe, for port: WKWebExtension.MessagePort, of extensionID: String, name: String, started: Date) {
            pipes[ObjectIdentifier(pipe)] = (pipe, port, extensionID, false, name, started)
            let previous = pipe.onExit
            pipe.onExit = {
                previous?()
                DispatchQueue.main.async { pipes[ObjectIdentifier(pipe)] = nil }
            }
        }
    }
}

/// Hosts that keep turning the browser away, given a rest.
///
/// A host may refuse a browser it doesn't know: 1Password's helper checks
/// who is calling and ends at once, and its extension asks again, so Lun
/// started a process every few seconds for as long as it ran (#134: about
/// 500 starts in an hour). Three ends in a row that come quickly and say
/// nothing are taken as no: the host isn't started again for half a
/// minute, then twice as long each time it says no again, up to ten
/// minutes. A host that runs a while or answers is a host that works, and
/// is started as before from then on.
struct HostRest: Equatable {
    /// An end this soon after the start, with nothing said, is a no.
    static let quick: TimeInterval = 2
    /// How many noes in a row before a rest.
    static let tries = 3
    static let first: TimeInterval = 30
    static let longest: TimeInterval = 600

    private(set) var noes = 0
    private(set) var rests = 0
    private(set) var until: Date?

    /// Whether the host may be started now.
    func open(at now: Date) -> Bool { until.map { now >= $0 } ?? true }

    /// How long the host is resting from `now`, if it is.
    func left(at now: Date) -> TimeInterval? {
        guard let until, now < until else { return nil }
        return until.timeIntervalSince(now)
    }

    /// A host ended `ran` seconds after it started, having said something
    /// or not. True when this end starts a rest.
    mutating func ended(after ran: TimeInterval, said: Bool, at now: Date) -> Bool {
        guard ran < HostRest.quick, !said else {
            self = HostRest()
            return false
        }
        noes += 1
        guard noes >= HostRest.tries else { return false }
        noes = 0
        let rest = min(HostRest.longest, HostRest.first * pow(2, Double(rests)))
        rests += 1
        until = now.addingTimeInterval(rest)
        return true
    }
}

/// One host program and the framing Chrome uses to talk to it.
@available(macOS 15.4, *)
final class HostPipe: @unchecked Sendable {
    /// The two waits below. Set only by tests, which would otherwise sit them out.
    nonisolated(unsafe) static var graces = (exit: exitGrace, kill: killGrace)

    /// How long a host that has exited may leave its output open (a child
    /// of its own still holding it) before the connection ends anyway. Not
    /// for a connected host whose group still runs: that one handed over,
    /// and its connection lasts until its output closes, as in Chrome.
    static let exitGrace: TimeInterval = 1.5
    /// How long a host has, once asked to stop, before it is killed, as in Chrome.
    static let killGrace: TimeInterval = 2
    /// The most a host may send in one message, as in Chrome.
    static let frameCap = 1 << 20
    /// The most a host may be sent in one, as in Chrome: far more than it
    /// may answer with.
    static let sendCap = 64 << 20
    /// A message past that, in Chrome's own words.
    struct TooLong: LocalizedError {
        var errorDescription: String? { "Message exceeded maximum allowed size of 64MiB." }
    }

    /// The most that may wait in memory for a host that has fallen behind, or
    /// stopped reading, before one more message ends the connection. Counted
    /// before that message, so one as long as `sendCap` still goes. A host at
    /// work is behind by a few at most, and Chrome, which has no limit here,
    /// would let one that hangs take memory for as long as its extension
    /// talks to it.
    static let waitingCap = 64 << 20
    /// The most a pipe holds, so the most that is written at a time.
    private static let pipeful = 1 << 16
    /// How long a host that is asked to stop may first go on taking what was
    /// sent to it before that. One that keeps up has it all already.
    static let lastWords: TimeInterval = 1

    private let process = Process()
    private let input = Ends()
    private let output = Ends()
    private var buffer = Data()
    private let lock = NSLock()
    /// Held around each use of the input handle, so it is never written once
    /// closed, and around what waits for it. Never for long: no write waits.
    private let writing = NSLock()
    /// What the host hasn't taken yet, in order, how much of the first piece
    /// its pipe has, and how many bytes the pieces are. Nothing for a host
    /// that keeps up. In pieces, each let go of once it has gone: one buffer
    /// growing as they came left several times its size behind in the
    /// allocator.
    private var waiting: [Data] = []
    private var taken = 0
    private var kept = 0
    /// Tells when the host's pipe has room again. Made for the first message
    /// that didn't fit, and running only while something waits.
    private var writer: DispatchSourceWrite?
    private var writerRuns = false
    /// No more messages are taken: the host is being stopped.
    private var refusing = false
    /// Stopped once what waits has gone (see stop).
    private var endsOnceWritten = false
    /// The host's name, for the log only.
    var name = ""
    var pid: pid_t? { process.isRunning ? process.processIdentifier : nil }
    var onMessage: ((Any) -> Void)?
    var onExit: (() -> Void)?
    /// Once the host's process has exited: how it ended (its status or the
    /// signal) and what came first, in plain words for a log. Nothing it sent.
    var onTerminated: ((String) -> Void)?
    private var waiters: [(id: Int, continuation: CheckedContinuation<Any?, Error>)] = []
    private var nextWaiter = 0
    private var stopped = false
    private var outputClosed = false
    private var finished = false
    private var inputClosed = false
    private var ending = false
    /// The host's process group, once it runs: Foundation starts each child
    /// as the leader of a group of its own, and whatever the host starts
    /// without leaving that group is in it. 0 if it couldn't be confirmed.
    private var group: pid_t = 0
    /// Whether the host's whole group is stopped with it, or the host alone.
    private let wholeGroup: Bool
    /// Reads the host's output; cancelled, it closes our end of it.
    private var reader: DispatchSourceRead?
    /// For a connected host: the kernel's names for our ends of its pipes,
    /// and when it started, to know what holds the other ends once it has
    /// gone (see strays).
    private var ours: Set<UInt64> = []
    private var began: UInt64 = 0

    /// Every host running, for a quit (weakly: the connection holds it).
    private static let runningLock = NSLock()
    nonisolated(unsafe) private static var running: [ObjectIdentifier: Weak] = [:]
    private final class Weak { weak var pipe: HostPipe?; init(_ pipe: HostPipe) { self.pipe = pipe } }

    private static var exited: Error { ExtensionNative.Refused(why: "Native host has exited.") }

    init(program: URL, origin: String, wholeGroup: Bool = true) {
        self.wholeGroup = wholeGroup
        process.executableURL = program
        process.arguments = [origin]
        process.standardInput = input.fileHandleForReading
        process.standardOutput = output.fileHandleForWriting
        process.standardError = FileHandle.nullDevice
        // A host that is already gone — refused to run, killed as it
        // started — would take the browser with it: writing to its closed
        // pipe raises SIGPIPE. Refused, the write only fails.
        _ = fcntl(input.fileHandleForWriting.fileDescriptor, F_SETNOSIGPIPE, 1)
        // A full pipe takes no more rather than making the writer wait: a
        // port's messages are written on the main thread. Only our end; the
        // host's reads wait as ever.
        _ = fcntl(input.fileHandleForWriting.fileDescriptor, F_SETFL, O_NONBLOCK)
        // Never made: nothing to close, and nothing is written to it.
        if !input.made { inputClosed = true }
    }

    /// A pipe made here rather than with Foundation's `Pipe`, which, with
    /// no descriptor left, gives back no pipe at all, unchecked: the first
    /// write to it then took the whole browser down (an extension asking
    /// its app something, hours into a session). Here the host just can't
    /// start. Each end is closed here, once, when its time comes — the
    /// child's as soon as the child has its own copy, ours when the host is
    /// stopped — never left to whoever last holds the connection (a port
    /// WebKit keeps, with its handlers, kept the pipes open with it).
    final class Ends: @unchecked Sendable {
        let fileHandleForReading: FileHandle
        let fileHandleForWriting: FileHandle
        let made: Bool
        private let lock = NSLock()
        private var fds: [Int32] = [-1, -1]

        init() {
            var fds: [Int32] = [-1, -1]
            if Darwin.pipe(&fds) == 0 {
                // Kept out of every other program Lun starts meanwhile.
                fds.forEach { _ = fcntl($0, F_SETFD, FD_CLOEXEC) }
                made = true
                self.fds = fds
            } else {
                made = false
            }
            fileHandleForReading = FileHandle(fileDescriptor: fds[0], closeOnDealloc: false)
            fileHandleForWriting = FileHandle(fileDescriptor: fds[1], closeOnDealloc: false)
        }

        var reading: Int32 { lock.lock(); defer { lock.unlock() }; return fds[0] }
        var writing: Int32 { lock.lock(); defer { lock.unlock() }; return fds[1] }
        func closeReading() { close(0) }
        func closeWriting() { close(1) }
        /// Runs `body` with the ends as they are, none closing meanwhile.
        func whileOpen<T>(_ body: (_ reading: Int32, _ writing: Int32) -> T) -> T {
            lock.lock(); defer { lock.unlock() }
            return body(fds[0], fds[1])
        }

        private func close(_ end: Int) {
            lock.lock()
            let fd = fds[end]
            fds[end] = -1
            lock.unlock()
            if fd >= 0 { _ = Darwin.close(fd) }
        }

        deinit { fds.forEach { if $0 >= 0 { _ = Darwin.close($0) } } }
    }

    func start() throws {
        guard input.made, output.made else {
            throw ExtensionNative.Refused(why: "Native host could not start: Lun has no file descriptors left.")
        }
        // Read with a source of our own rather than a FileHandle's
        // readabilityHandler: cancelling it closes our end once no read is
        // under way, so the descriptor goes with the host, never later.
        let fd = output.reading
        let ends = output
        let source = DispatchSource.makeReadSource(fileDescriptor: fd, queue: DispatchQueue(label: "HostPipe.output"))
        source.setEventHandler { [weak self] in
            var bytes = [UInt8](repeating: 0, count: 65_536)
            let count = Darwin.read(fd, &bytes, bytes.count)
            guard let self else { return }
            if count > 0 { return self.take(Data(bytes[0..<count])) }
            if count < 0, errno == EAGAIN || errno == EINTR { return }
            // Its end of the input still tells strays apart (see end).
            self.stopReading()
            self.lock.lock()
            self.outputClosed = true
            self.lock.unlock()
            self.finish()
            // As in Chrome, a host whose output has closed is done with,
            // even if it runs on.
            self.end()
        }
        source.setCancelHandler { ends.closeReading() }
        lock.lock()
        reader = source
        lock.unlock()
        source.resume()
        // A host may exit the moment its last reply is written, before that
        // reply has been read: the end is when its output closes, as in
        // Chrome. But a child of the host's may hold that output open long
        // after, so an exit ends things after a grace in any case.
        process.terminationHandler = { [weak self] process in
            guard let self else { return }
            self.lock.lock()
            let now = self.stopped || self.outputClosed
            let first = self.stopped ? "stopped by the browser" : self.outputClosed ? "its output closed first" : "exited on its own"
            self.lock.unlock()
            let how = process.terminationReason == .uncaughtSignal
                ? "signal \(process.terminationStatus)" : "status \(process.terminationStatus)"
            // A connected host that handed its work to a child of its own
            // and exited (1Password's helper, idea 1689): the child holds
            // its input and output and is the one talking. Chrome ends a
            // connection when the host's output closes, never at the exit
            // of the process it started, so the connection stays, and goes
            // with the whole group when either end lets go (see signal).
            let handedOver = !now && self.handedOver
            self.onTerminated?("\(how), \(handedOver ? "handed over to a process of its own that holds the connection" : first)")
            if now {
                self.finish()
            } else if !handedOver {
                DispatchQueue.global().asyncAfter(deadline: .now() + Self.graces.exit) { self.finish(); self.end() }
            }
        }
        // The host's start, should it be gone (and reaped) before it can be
        // asked: nothing started earlier is ever taken for a stray.
        var now = timeval()
        gettimeofday(&now, nil)
        let spawning = UInt64(now.tv_sec) * 1_000_000 + UInt64(now.tv_usec)
        do { try process.run() } catch {
            // Every end let go, so nothing keeps a descriptor.
            stopReading()
            closeChildEnds()
            closeInput()
            throw error
        }
        let pid = process.processIdentifier
        // Taken while the child's ends are still ours: the kernel names a
        // pipe's end after its own, so what holds them later can be told.
        let known: Set<UInt64> = wholeGroup ? Set([input.writing, output.reading].compactMap { Self.pipeName(getpid(), $0) }) : []
        let started = wholeGroup ? (Self.began(pid) ?? spawning) : nil
        // The child has its own copies now. Ours held on, its input would
        // never end and its output never close (Foundation's Pipe did this).
        closeChildEnds()
        lock.lock()
        if wholeGroup, pid > 0, getpgid(pid) == pid { group = pid }
        ours = known
        if let started { began = started }
        lock.unlock()
        Self.runningLock.lock()
        Self.running[ObjectIdentifier(self)] = Weak(self)
        Self.runningLock.unlock()
    }

    private func closeChildEnds() {
        input.closeReading()
        output.closeWriting()
    }

    private func stopReading() {
        lock.lock()
        let reader = self.reader
        lock.unlock()
        reader?.cancel()
    }

    /// Closes our end of the host's input, once, and lets go of what waited.
    private func closeInput() {
        writing.lock()
        defer { writing.unlock() }
        guard !inputClosed else { return }
        inputClosed = true
        forget()
        // Watched, the descriptor is closed once the watching has ended (see
        // watch): libdispatch takes the app down over one closed under it.
        guard let writer else { return input.closeWriting() }
        writer.cancel()
        // One at rest never hears that it was cancelled.
        if !writerRuns { writer.resume() }
        self.writer = nil
    }

    deinit {
        reader?.cancel()
        closeInput()
    }

    /// A connected host's processes that left its group yet still hold the
    /// other end of its pipes: a host may start a child that makes a session
    /// of its own (setsid, as a program going to the background does) and
    /// exit. Such a child is beyond the reach of the group's signals and,
    /// some ignoring the end of their input, ran on after every connection,
    /// one more each time 1Password's extension connected again. Only a
    /// process of this user, started no earlier than the host, and holding an end of a pipe Lun made for
    /// this host while Lun's end is still open: nothing else can hold it
    /// but what the host started (or handed it to). Never for a one-shot
    /// message, whose host is stopped by its pid only.
    private func strays() -> [(pid: pid_t, began: UInt64)] {
        lock.lock()
        let ours = self.ours, began = self.began
        lock.unlock()
        guard wholeGroup, !ours.isEmpty, began > 0 else { return [] }
        // Only through an end of ours still open, and held open for the
        // whole look: once both ends of a pipe have gone the kernel frees
        // it, and a pipe made next anywhere may be given the same name, its
        // holder then taken for ours (the output's end closes as soon as
        // the host's output does, before end looks).
        return input.whileOpen { _, writing in
            output.whileOpen { reading, _ in
                let open = Set([writing, reading].compactMap { Self.pipeName(getpid(), $0) }).intersection(ours)
                guard !open.isEmpty else { return [] }
                return Self.holders(of: open).compactMap { pid in
                    guard let them = Self.began(pid), them >= began else { return nil }
                    return (pid, them)
                }
            }
        }
    }

    /// Signals each stray, unless its pid has since gone to another process.
    private static func signal(_ strays: [(pid: pid_t, began: UInt64)], _ signal: Int32) {
        for stray in strays where began(stray.pid) == stray.began {
            _ = kill(stray.pid, signal)
        }
    }

    private static func alive(_ strays: [(pid: pid_t, began: UInt64)]) -> Bool {
        strays.contains { began($0.pid) == $0.began }
    }

    /// The kernel's name for the pipe end `fd` of `pid` holds, and for the end
    /// at the other side: matched, they say who holds which end of one pipe.
    private static func pipeEnds(_ pid: pid_t, _ fd: Int32) -> (own: UInt64, peer: UInt64)? {
        var info = pipe_fdinfo()
        let size = Int32(MemoryLayout<pipe_fdinfo>.size)
        guard fd >= 0, proc_pidfdinfo(pid, fd, PROC_PIDFDPIPEINFO, &info, size) == size else { return nil }
        return (info.pipeinfo.pipe_handle, info.pipeinfo.pipe_peerhandle)
    }

    private static func pipeName(_ pid: pid_t, _ fd: Int32) -> UInt64? {
        pipeEnds(pid, fd).map(\.own).flatMap { $0 == 0 ? nil : $0 }
    }

    /// When a process of this user started (microseconds), if it runs:
    /// with its pid, what tells it from a later process given the same pid.
    private static func began(_ pid: pid_t) -> UInt64? {
        guard pid > 0 else { return nil }
        var info = proc_bsdinfo()
        let size = Int32(MemoryLayout<proc_bsdinfo>.size)
        guard proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, size) == size, info.pbi_uid == getuid() else { return nil }
        return info.pbi_start_tvsec * 1_000_000 + info.pbi_start_tvusec
    }

    /// Every other process of this user holding the far end of one of `ends`.
    private static func holders(of ends: Set<UInt64>) -> [pid_t] {
        let me = getpid()
        let room = proc_listpids(UInt32(PROC_UID_ONLY), UInt32(getuid()), nil, 0)
        guard room > 0 else { return [] }
        var pids = [pid_t](repeating: 0, count: Int(room) / MemoryLayout<pid_t>.size + 64)
        let got = proc_listpids(UInt32(PROC_UID_ONLY), UInt32(getuid()), &pids, Int32(pids.count * MemoryLayout<pid_t>.size))
        guard got > 0 else { return [] }
        var found: [pid_t] = []
        for pid in pids.prefix(Int(got) / MemoryLayout<pid_t>.size) where pid > 0 && pid != me {
            let need = proc_pidinfo(pid, PROC_PIDLISTFDS, 0, nil, 0)
            guard need > 0 else { continue }
            var fds = [proc_fdinfo](repeating: proc_fdinfo(), count: Int(need) / MemoryLayout<proc_fdinfo>.size + 8)
            let listed = proc_pidinfo(pid, PROC_PIDLISTFDS, 0, &fds, Int32(fds.count * MemoryLayout<proc_fdinfo>.size))
            guard listed > 0 else { continue }
            let holds = fds.prefix(Int(listed) / MemoryLayout<proc_fdinfo>.size).contains { fd in
                fd.proc_fdtype == UInt32(PROX_FDTYPE_PIPE) && pipeEnds(pid, fd.proc_fd).map { ends.contains($0.peer) } == true
            }
            if holds { found.append(pid) }
        }
        return found
    }

    /// Sends `signal` to the host and to anything it started in its group.
    /// A host may hand its work to a child and exit at once (1Password's
    /// helper was seen to): the browser sees its own child end, while the
    /// one doing the work, now a child of launchd, ran on with nothing to
    /// stop it, one more at each connection, 181 of them in two days (idea
    /// 1549). The group outlives its leader while any of it runs, and its
    /// id isn't given to another process meanwhile, so it is signalled even
    /// after the host itself has gone.
    private func signal(_ signal: Int32) {
        lock.lock()
        let group = self.group
        lock.unlock()
        if group > 0 {
            // Once the host itself has been reaped, a process with the
            // group's id is a newcomer that was given it again: its group
            // isn't ours.
            if !process.isRunning, kill(group, 0) == 0 || errno == EPERM { return }
            _ = kill(-group, signal)
        } else if process.isRunning, process.processIdentifier > 0 {
            _ = kill(process.processIdentifier, signal)
        }
    }

    /// Lun is quitting: each host's input closed and SIGTERM to its
    /// group, a moment for them to go, then SIGKILL to what is left. Not
    /// the usual two seconds: the app is on its way out.
    static func stopAll(within grace: TimeInterval = 0.3) {
        runningLock.lock()
        let pipes = running.values.compactMap(\.pipe)
        running = [:]
        runningLock.unlock()
        guard !pipes.isEmpty else { return }
        // Found while our ends are open (see strays).
        let strays = pipes.flatMap { $0.strays() }
        for pipe in pipes {
            pipe.lock.lock()
            pipe.stopped = true
            pipe.ending = true
            pipe.lock.unlock()
            pipe.stopReading()
            pipe.closeInput()
            pipe.signal(SIGTERM)
        }
        signal(strays, SIGTERM)
        let until = Date().addingTimeInterval(grace)
        while Date() < until, pipes.contains(where: { $0.groupRuns }) || alive(strays) { usleep(20_000) }
        pipes.forEach { $0.signal(SIGKILL) }
        signal(strays, SIGKILL)
    }

    /// Whether a host that has exited left a process of its own running in
    /// its group to carry on the connection: only for a connected host
    /// (`wholeGroup`, which is stopped with its group), never for a one-shot
    /// message, whose answer the host itself gives.
    private var handedOver: Bool {
        lock.lock()
        let group = self.group
        lock.unlock()
        guard wholeGroup, !process.isRunning else { return false }
        if group > 0, kill(-group, 0) == 0 { return true }
        // Or to one that left the group and holds the connection (see strays).
        return !strays().isEmpty
    }

    /// Whether the host, or anything left in its group, still runs.
    private var groupRuns: Bool {
        lock.lock()
        let group = self.group
        lock.unlock()
        return group > 0 ? kill(-group, 0) == 0 : process.isRunning
    }

    func stop() {
        lock.lock()
        stopped = true
        lock.unlock()
        // Nothing more is heard (see take); the reader itself goes in end,
        // once what holds the host's ends has been looked for.
        // Ended too when the host itself has already exited: what it left
        // running in its group goes with it.
        if !process.isRunning { finish() }
        // What was sent before the stop is still written, as it was when a
        // write waited: an extension may hand its app something long and let
        // go of the port at once. Only for so long, for a host that hangs.
        writing.lock()
        refusing = true
        endsOnceWritten = !waiting.isEmpty
        let behind = endsOnceWritten
        writing.unlock()
        guard behind else { return end() }
        DispatchQueue.global().asyncAfter(deadline: .now() + Self.lastWords) { self.end() }
    }

    /// Hands the host a message, and never waits for it: what its pipe has no
    /// room for goes on later, in order. A host that keeps up has a message
    /// in its pipe by the time this returns, as in Chrome.
    func write(_ message: Any) throws {
        let json = try JSONSerialization.data(withJSONObject: message, options: [.fragmentsAllowed])
        guard json.count <= Self.sendCap else { throw TooLong() }
        var length = UInt32(json.count).littleEndian
        var frame = Data(bytes: &length, count: 4)
        frame.append(json)
        writing.lock()
        guard !inputClosed, !refusing else {
            writing.unlock()
            throw Self.exited
        }
        guard kept < Self.waitingCap else {
            refusing = true
            forget()
            writing.unlock()
            // As a host announcing a message past the cap: the connection
            // ends, and the extension hears that its port has.
            finish()
            stop()
            throw ExtensionNative.Refused(why: "Native host stopped reading, with \(Self.waitingCap >> 20) MB waiting for it")
        }
        defer { writing.unlock() }
        kept += frame.count
        // Small ones share a piece, so that many of them go in one write.
        if let last = waiting.indices.last, waiting[last].count + frame.count <= Self.pipeful {
            return waiting[last].append(frame)
        }
        waiting.append(frame)
        guard waiting.count == 1 else { return }
        try push()
        if !waiting.isEmpty { watch() }
    }

    /// How many bytes are kept for the host, for the tests.
    var held: Int {
        writing.lock()
        defer { writing.unlock() }
        return kept
    }

    /// Gives the host's pipe as much of what waits as it has room for now,
    /// and no more than a pipe holds: a host that reads as fast as it is
    /// written to would have the lock held for all of it. Called with
    /// `writing` held.
    private func push() throws {
        guard let first = waiting.first else { return }
        let fd = input.fileHandleForWriting.fileDescriptor
        var count: Int
        repeat {
            count = first.withUnsafeBytes { Darwin.write(fd, $0.baseAddress! + taken, min($0.count - taken, Self.pipeful)) }
        } while count < 0 && errno == EINTR
        if count < 0 {
            if errno == EAGAIN { return }
            // Nobody reads it any more: what waits behind it can't go either.
            forget()
            throw ExtensionNative.Refused(why: "Error when communicating with the native messaging host.")
        }
        taken += count
        guard taken == first.count else { return }
        waiting.removeFirst()
        kept -= first.count
        taken = 0
    }

    /// Lets go of everything that waits. Called with `writing` held.
    private func forget() {
        waiting = []
        taken = 0
        kept = 0
    }

    /// Writes on as the host reads, on a queue of its own, until nothing
    /// waits. Called with `writing` held.
    private func watch() {
        guard !writerRuns else { return }
        writerRuns = true
        if let writer { return writer.resume() }
        let ends = input
        let source = DispatchSource.makeWriteSource(fileDescriptor: input.fileHandleForWriting.fileDescriptor, queue: DispatchQueue(label: "HostPipe.input"))
        source.setEventHandler { [weak self] in self?.writeOn() }
        source.setCancelHandler { ends.closeWriting() }
        writer = source
        source.resume()
    }

    /// The host's pipe has room, or nobody reads it any more.
    private func writeOn() {
        writing.lock()
        guard !inputClosed else { return writing.unlock() }
        var failed: Error?
        do { try push() } catch { failed = error }
        let done = waiting.isEmpty
        if done, writerRuns {
            writerRuns = false
            writer?.suspend()
        }
        let ends = done && endsOnceWritten
        writing.unlock()
        if let failed {
            ExtensionNative.log.notice("What waited for host \(self.name, privacy: .public) wasn't sent: \(failed.localizedDescription, privacy: .public)")
            // Whoever asked something hears it here: the write itself had
            // long returned.
            fail(failed)
        }
        if ends { end() }
    }

    func readOne() async throws -> Any? {
        try await withCheckedThrowingContinuation { continuation in
            if wait(continuation) == nil { continuation.resume(throwing: Self.exited) }
        }
    }

    /// Writes `message` and reads the reply. The reply's waiter is in place
    /// before the message goes, so a host quick to answer isn't missed.
    func request(_ message: Any) async throws -> Any? {
        try await withCheckedThrowingContinuation { continuation in
            guard let id = wait(continuation) else { return continuation.resume(throwing: Self.exited) }
            do {
                try write(message)
            } catch {
                // Unless a reply or the end got to it first.
                lock.lock()
                let index = waiters.firstIndex { $0.id == id }
                if let index { waiters.remove(at: index) }
                lock.unlock()
                if index != nil { continuation.resume(throwing: error) }
            }
        }
    }

    /// Adds a waiter for the next message, or nil once the connection has ended.
    private func wait(_ continuation: CheckedContinuation<Any?, Error>) -> Int? {
        lock.lock()
        defer { lock.unlock() }
        guard !finished else { return nil }
        nextWaiter += 1
        waiters.append((nextWaiter, continuation))
        return nextWaiter
    }

    private func take(_ chunk: Data) {
        lock.lock()
        guard !finished, !stopped else { return lock.unlock() }
        buffer.append(chunk)
        var messages: [Any] = []
        var overlong = false
        var dropped = 0
        while buffer.count >= 4 {
            let length = Int(buffer.prefix(4).withUnsafeBytes { $0.loadUnaligned(as: UInt32.self).littleEndian })
            if length > Self.frameCap { overlong = true; buffer = Data(); break }
            guard buffer.count >= 4 + length else { break }
            let body = buffer.subdata(in: 4..<(4 + length))
            buffer.removeSubrange(0..<(4 + length))
            if let message = try? JSONSerialization.jsonObject(with: body, options: [.fragmentsAllowed]) {
                messages.append(message)
            } else {
                dropped += 1
            }
        }
        var handed: [(CheckedContinuation<Any?, Error>, Any)] = []
        for message in messages where !waiters.isEmpty {
            handed.append((waiters.removeFirst().continuation, message))
        }
        let rest = messages.dropFirst(handed.count)
        lock.unlock()
        handed.forEach { $0.0.resume(returning: $0.1) }
        rest.forEach { onMessage?($0) }
        // As in Chrome, a host claiming a message past the cap is done with;
        // what it sent before that in the same read is still heard.
        if dropped > 0 {
            ExtensionNative.log.notice("Host \(self.name, privacy: .public) sent \(dropped, privacy: .public) message(s) that aren't JSON: not passed on")
        }
        if overlong {
            ExtensionNative.log.notice("Host \(self.name, privacy: .public) announced a message over 1 MB: the connection ends, as in Chrome")
            finish(); end()
        }
    }

    /// Stops the host as Chrome does: its input closed and SIGTERM, then
    /// SIGKILL if it is still running after a grace.
    private func end() {
        lock.lock()
        let first = !ending
        ending = true
        lock.unlock()
        guard first else { return }
        // Off the caller's thread: looking for strays takes a moment. They
        // are looked for before our ends close: the kernel forgets which
        // pipe was whose once one end has gone.
        DispatchQueue.global().async {
            let strays = self.strays()
            if !strays.isEmpty {
                ExtensionNative.log.notice("Host \(self.name, privacy: .public) left \(strays.count, privacy: .public) process(es) outside its group holding its connection: stopped with it")
                Self.signal(strays, SIGTERM)
                DispatchQueue.global().asyncAfter(deadline: .now() + Self.graces.kill) { Self.signal(strays, SIGKILL) }
            }
            self.stopReading()
            self.closeInput()
        }
        // The host and its group, even once the host itself has exited:
        // what it left in the group goes with it (see signal).
        signal(SIGTERM)
        DispatchQueue.global().asyncAfter(deadline: .now() + Self.graces.kill) {
            self.signal(SIGKILL)
            Self.runningLock.lock()
            Self.running[ObjectIdentifier(self)] = nil
            Self.runningLock.unlock()
        }
    }

    private func finish() {
        lock.lock()
        guard !finished else { return lock.unlock() }
        finished = true
        let exit = onExit
        onExit = nil
        lock.unlock()
        fail(Self.exited)
        exit?()
    }

    /// Tells everyone waiting for a reply that none will come.
    private func fail(_ error: Error) {
        lock.lock()
        let pending = waiters
        waiters = []
        lock.unlock()
        pending.forEach { $0.continuation.resume(throwing: error) }
    }
}
