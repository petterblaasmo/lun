import Foundation

// A few seconds of a process, as macOS's own `sample` saw it: the stack of
// every thread, looked at a hundred times a second. It is what a developer
// asks for first when a page is slow, and what nobody can be asked to make
// and read through before sending it: a thousand lines, with the paths of
// everything loaded on the Mac in them.
//
// So nothing is taken out of it here to make the text a person reads
// (SlowReport.swift). Four things are read from it and the rest isn't there:
// how much of the time the main thread was busy, the way down to where most
// of that time went, the functions that took it themselves, and the other
// threads that were at work. A function is named only when it is the
// system's, by where the system keeps its own code: names there are Apple's,
// and hold nothing of a page or a person.

struct Sampled: Equatable, Sendable {
    /// A function or a thread, and in how many of the looks it was at work.
    struct Share: Equatable, Sendable {
        let name: String
        let count: Int
    }

    /// The looks taken at the main thread, and those it was busy in: not
    /// asleep in its run loop, waiting for something to do. Waiting for
    /// anything else (another process, a lock) counts as busy: nothing else
    /// gets done meanwhile.
    let looks: Int
    let busy: Int
    /// From the run loop's call down to where most of the busy time went.
    let path: [Share]
    /// The functions the busy time was spent in themselves, most first.
    let most: [Share]
    /// The other threads that did anything, by name, most first.
    let others: [Share]

    /// `own`: the process's name when it is Lun's. Its code is given as
    /// places in it, as a crash's is (CrashReport): the names in what is
    /// shipped are the wrong ones. Nil for what isn't a sample.
    init?(_ text: String, own: String? = nil) {
        let lines = text.components(separatedBy: "\n")
        guard let start = lines.firstIndex(of: "Call graph:") else { return nil }
        let apple = Self.system(in: lines)
        let base = lines[..<start].first { $0.hasPrefix("Load Address:") }
            .flatMap { Self.address(in: $0) }

        var threads: [Thread] = []
        for line in lines[(start + 1)...] {
            guard let (depth, count, words) = Self.cut(line) else {
                // The end of the graph; before it, a line that is none of it.
                if threads.isEmpty || !line.trimmingCharacters(in: .whitespaces).isEmpty { continue }
                break
            }
            if depth == 0 {
                threads.append(Thread(name: Self.thread(words), main: threads.isEmpty, looks: count))
            } else if !threads.isEmpty {
                let (symbol, image, at) = Self.frame(words)
                let name = Self.name(symbol, in: image, at: at, own: own, base: base, apple: apple)
                threads[threads.count - 1].add(depth: depth, count: count, symbol: symbol, name: name)
            }
        }
        guard let main = threads.first, main.looks > 0 else { return nil }
        looks = main.looks
        let (all, path, itself) = main.work()
        busy = all
        self.path = path
        most = Self.ranked(itself)
        others = Self.ranked(threads.dropFirst().reduce(into: [:]) { $0[$1.name, default: 0] += $1.work().busy })
    }

    init(looks: Int, busy: Int, path: [Share] = [], most: [Share] = [], others: [Share] = []) {
        self.looks = looks
        self.busy = busy
        self.path = path
        self.most = most
        self.others = others
    }

    /// Of the looks, in percent.
    func percent(_ count: Int) -> Int { Int((Double(count) / Double(max(1, looks)) * 100).rounded()) }

    private static func ranked(_ counts: [String: Int]) -> [Share] {
        counts.filter { $0.value > 0 }.map { Share(name: $0.key, count: $0.value) }
            .sorted { ($1.count, $0.name) < ($0.count, $1.name) }
    }

    // MARK: - a thread

    private struct Thread {
        struct Frame {
            let depth: Int
            let count: Int
            let symbol: String
            let name: String
            let parent: Int?
            /// Asleep here, or in something called from here.
            let resting: Bool
            var inside = 0
        }

        let name: String
        let main: Bool
        let looks: Int
        private var frames: [Frame] = []
        /// The frames down to the last one read.
        private var open: [Int] = []

        init(name: String, main: Bool, looks: Int) {
            self.name = name
            self.main = main
            self.looks = looks
        }

        mutating func add(depth: Int, count: Int, symbol: String, name: String) {
            while let last = open.last, frames[last].depth >= depth { open.removeLast() }
            let parent = open.last
            if let parent { frames[parent].inside += count }
            // The main thread rests in one place. Asleep anywhere else, it
            // is waiting for something, and the page with it.
            let rests = main ? symbol == "__CFRunLoopServiceMachPort" : Sampled.waits.contains(symbol)
            frames.append(Frame(depth: depth, count: count, symbol: symbol, name: name, parent: parent,
                                resting: rests || parent.map { frames[$0].resting } == true))
            open.append(frames.count - 1)
        }

        func work() -> (busy: Int, path: [Share], itself: [String: Int]) {
            var busy = [Int](repeating: 0, count: frames.count)
            var children = [[Int]](repeating: [], count: frames.count)
            var itself: [String: Int] = [:]
            var all = 0
            // Every frame after the one that called it: from the last up,
            // what was called is counted before what called it.
            for at in frames.indices.reversed() {
                let frame = frames[at]
                if !frame.resting {
                    let own = max(0, frame.count - frame.inside)
                    busy[at] += own
                    if own > 0 { itself[frame.name, default: 0] += own }
                }
                if let parent = frame.parent { busy[parent] += busy[at]; children[parent].append(at) } else { all += busy[at] }
            }
            var way: [Int] = []
            var next = frames.indices.filter { frames[$0].parent == nil }
            while let most = next.max(by: { (busy[$0], $1) < (busy[$1], $0) }), busy[most] > 0 {
                way.append(most)
                next = children[most]
            }
            // The run loop's own calls are the same in every sample, and
            // the last of them is where the work begins.
            let begins = way.lastIndex { at in
                Sampled.starts.contains(frames[at].symbol) || Sampled.loops.contains { frames[at].symbol.hasPrefix($0) }
            }.map { $0 + 1 } ?? 0
            var path: [Share] = []
            for at in way[min(begins, way.count)...] where path.last?.name != frames[at].name {
                path.append(Share(name: frames[at].name, count: busy[at]))
            }
            return (all, path, itself)
        }
    }

    /// Where a thread with nothing to do sleeps.
    private static let waits: Set<String> = [
        "mach_msg2_trap", "mach_msg_trap", "__workq_kernreturn", "__psynch_cvwait", "__psynch_mutexwait", "__ulock_wait",
        "__ulock_wait2", "__semwait_signal", "semaphore_wait_trap", "semaphore_timedwait_trap", "semaphore_wait_signal_trap",
        "kevent", "kevent64", "kevent_id", "kevent_qos", "__select", "__pselect", "poll", "read", "__sigwait", "__sigsuspend",
    ]

    /// What calls everything else: how a process starts, and its run loop.
    private static let starts: Set<String> = ["start", "main", "xpc_main", "_xpc_main", "_xpc_objc_main", "-[NSApplication run]"]
    private static let loops = ["__CFRUNLOOP_IS_", "__CFRunLoopDo", "_dispatch_main_queue_"]

    // MARK: - a line

    /// "    +     ! 260 name  (in Image) + 20  [0x1b127475c]": how far in,
    /// how often, and the rest.
    private static func cut(_ line: String) -> (depth: Int, count: Int, words: Substring)? {
        guard let first = line.firstIndex(where: { !" +!:|".contains($0) }), line[first].isASCII, line[first].isNumber,
              let end = line[first...].firstIndex(of: " "), let count = Int(line[first..<end]) else { return nil }
        let column = line.distance(from: line.startIndex, to: first)
        guard column >= 4 else { return nil }
        return ((column - 4) / 2, count, line[line.index(after: end)...])
    }

    private static func frame(_ words: Substring) -> (symbol: String, image: String, at: UInt64?) {
        let at = words.range(of: "[0x", options: .backwards).flatMap { address(in: words[$0.lowerBound...]) }
        guard let cut = words.range(of: "  (in ") ?? words.range(of: " (in "),
              let end = words[cut.upperBound...].firstIndex(of: ")") else { return ("", "", at) }
        return (words[..<cut.lowerBound].trimmingCharacters(in: .whitespaces), String(words[cut.upperBound..<end]), at)
    }

    private static func address(in words: some StringProtocol) -> UInt64? {
        guard let start = words.range(of: "0x") else { return nil }
        return UInt64(words[start.upperBound...].prefix(while: \.isHexDigit), radix: 16)
    }

    /// The names of the images kept where macOS keeps its own code, from the
    /// list at the end. One that something else has too is left out.
    private static func system(in lines: [String]) -> Set<String> {
        guard let start = lines.firstIndex(where: { $0.hasPrefix("Binary Images:") }) else { return [] }
        var apple: Set<String> = [], other: Set<String> = []
        for line in lines[(start + 1)...] {
            guard let cut = line.range(of: "> /") else { continue }
            let path = "/" + line[cut.upperBound...]
            let name = path.components(separatedBy: "/").last ?? ""
            let ours = (path.hasPrefix("/System/") && !path.hasPrefix("/System/Volumes/Data/")) || path.hasPrefix("/usr/lib/")
            if ours { apple.insert(name) } else { other.insert(name) }
        }
        return apple.subtracting(other)
    }

    // MARK: - names

    /// "Thread_46412634: JIT Worklist Helper Thread", or a queue's:
    /// "Thread_46412571   DispatchQueue_13: com.apple.root.default-qos  (concurrent)".
    private static func thread(_ words: Substring) -> String {
        guard let colon = words.range(of: ": ") else { return unnamed }
        let name = words[colon.upperBound...].components(separatedBy: "  ")[0].trimmingCharacters(in: .whitespaces)
        let known = #"^(com\.apple\.|com\.lunbrowser\.|WebCore|WebKit|JavaScriptCore|JSC|JIT|WTF|Wasm|Heap|CVDisplayLink|caulk|AudioSession)[A-Za-z0-9 :._-]{0,60}$"#
        return name.range(of: known, options: .regularExpression) == nil ? unnamed : name
    }

    static let unnamed = "without a name"
    /// What a page's own code comes to: made as it runs, so in no file.
    static let script = "JavaScript"

    private static func name(_ symbol: String, in image: String, at: UInt64?, own: String?, base: UInt64?, apple: Set<String>) -> String {
        if image == "<unknown binary>" { return script }
        if image == own {
            guard let at, let base, at >= base else { return image }
            return "\(image) + \(at - base)"
        }
        guard apple.contains(image) else {
            // Something else's code: whose it is may be the whole answer.
            return image.range(of: #"^[A-Za-z0-9_ .+-]{1,60}$"#, options: .regularExpression) == nil ? "?" : image
        }
        let name = tidy(symbol)
        return name.isEmpty || symbol == "???" ? image : name
    }

    /// A function's name without what it was given: C++ writes every type
    /// out, and a name can be a page long.
    static func tidy(_ symbol: String) -> String {
        var rest = Substring(symbol.replacingOccurrences(of: "(anonymous namespace)::", with: ""))
        // A piece of work put off till later is named by who put it off.
        for wrapper in ["non-virtual thunk to ", "WTF::Detail::CallableWrapper<"] where rest.hasPrefix(wrapper) {
            rest = rest.dropFirst(wrapper.count)
        }
        var name = "", depth = 0, last: Character = " "
        for letter in rest {
            if letter == "<" || letter == "(" {
                depth += 1
            } else if letter == ")" || (letter == ">" && last != "-") {
                depth = max(0, depth - 1)
            } else if depth == 0 {
                name.append(letter)
            }
            last = letter
        }
        for end in [",", "::$_", "::'lambda", "::{lambda"] {
            if let cut = name.range(of: end) { name = String(name[..<cut.lowerBound]) }
        }
        var words = name.split(separator: " ")
        if words.last == "const" { words.removeLast() }
        // "void WebCore::layout": what it hands back isn't its name.
        if name.contains("::"), let last = words.last { words = [last] }
        name = words.joined(separator: " ")
        guard name.range(of: #"^[A-Za-z0-9_$.:+\[\]#@~&*=!/|^%> -]+$"#, options: .regularExpression) != nil else { return "" }
        return String(name.prefix(80))
    }
}

/// `/usr/bin/sample` run on one process, for as long as is asked. It comes
/// with every Mac, and may look at a page's process and at Lun's own: macOS
/// lets it, where it wouldn't let Lun. Told to write where Lun is reading,
/// so nothing is left in /tmp, which is where it puts one otherwise.
final class SampleRun: @unchecked Sendable {
    static let tool = URL(fileURLWithPath: "/usr/bin/sample")

    private let process = Process()
    private let lock = NSLock()
    private var started = false, stopped = false

    /// A look every ten milliseconds: each stops the process for a moment,
    /// and one every millisecond, its own choice, would slow what it is to
    /// measure.
    init(_ pid: pid_t, seconds: Int) {
        process.executableURL = Self.tool
        process.arguments = ["\(pid)", "\(seconds)", "10", "-file", "/dev/stdout"]
        process.standardInput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
    }

    /// What it saw, read off the main thread; nil when macOS wouldn't, the
    /// process went, or it was stopped.
    func result(own: String? = nil) async -> Sampled? {
        await withCheckedContinuation { done in
            DispatchQueue.global(qos: .userInitiated).async { [self] in
                let pipe = Pipe()
                process.standardOutput = pipe
                guard start() else { return done.resume(returning: nil) }
                let said = pipe.fileHandleForReading.readDataToEndOfFile()
                process.waitUntilExit()
                done.resume(returning: process.terminationStatus == 0 ? Sampled(String(decoding: said, as: UTF8.self), own: own) : nil)
            }
        }
    }

    private func start() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        guard !stopped, (try? process.run()) != nil else { return false }
        started = true
        return true
    }

    func stop() {
        lock.lock()
        defer { lock.unlock() }
        stopped = true
        if started, process.isRunning { process.terminate() }
    }
}
