import Foundation
import SQLite3

/// A year of history, killed and measured, with the app's own files and the
/// stubs beside this one (year.sh program …):
///
///   kill [rounds]    a child writes and forgets pages, says so once `flush`
///                    has returned, and is killed (SIGKILL) at a moment nobody
///                    chose. The next launch has every page it said, each
///                    once, counted right, and none of those forgotten in any
///                    file.
///   full FOLDER      FOLDER is on a small disk: visits until it is full, and
///                    then with room again.
///   measure [pages]  what a history of that many costs. Alone on the Mac,
///                    for the numbers to mean anything.
///
/// Built with -D BEFORE and an older Lun's files, `measure` has the parts
/// that one had.
@main
@MainActor
enum Year {
    static func main() async {
        setvbuf(stdout, nil, _IOLBF, 0)
        var words = Array(CommandLine.arguments.dropFirst())
        let what = words.isEmpty ? "" : words.removeFirst()
        switch what {
        #if !BEFORE
        case "kill": await kill(rounds: words.first.flatMap(Int.init) ?? 60)
        case "child": await child(from: Int(words[0]) ?? 0)
        case "full": await full(words[0])
        case "clear": await clear()
        #endif
        case "measure": await measure(words.first.flatMap(Int.init) ?? 100_000)
        case "launch": await launch()
        default: print("kill [rounds], full FOLDER or measure [pages]"); exit(2)
        }
    }

    // MARK: - made-up pages

    static let sites = 900
    static func url(_ i: Int) -> URL { URL(string: "https://www.site\(i % sites).example/reading/\(i / sites)/a-page-about-\(subjects[i % subjects.count])-\(i)?from=list")! }
    static func title(_ i: Int) -> String { "All about \(subjects[i % subjects.count]) and \(subjects[(i / 7) % subjects.count]), number \(i) · Site \(i % sites)" }
    static let subjects = ["lighthouses", "sourdough", "timetables", "sweaters", "cabins", "weather", "bicycles", "gardens", "chess", "coffee", "maps"]

    static func ms(_ since: DispatchTime) -> Double { Double(DispatchTime.now().uptimeNanoseconds - since.uptimeNanoseconds) / 1e6 }
    static func say(_ what: String, _ value: String) { print("  \(what.padding(toLength: 58, withPad: " ", startingAt: 0)) \(value)") }
    static func ms(_ value: Double) -> String { value < 10 ? String(format: "%.2f ms", value) : String(format: "%.0f ms", value) }
    static func size(_ name: String) -> Int {
        ((try? FileManager.default.attributesOfItem(atPath: Store.file(name).path))?[.size] as? Int) ?? 0
    }

    // MARK: - killed

    #if !BEFORE
    /// Pages from `start` on, one after another; what `flush` has returned
    /// for is said. A page seen again and again, one forgotten now and then,
    /// and a batch from another browser, too.
    static func child(from start: Int) async {
        let history = History()
        await history.ready()
        print("ready")
        var seen = 0
        for i in start..<start + 1_000_000 {
            history.record(url(i), title: title(i))
            history.record(URL(string: "https://again.example/and-again")!, title: "Again")
            seen += 1
            if i % 7 == 0 { history.retitle(url(i), title(i) + " (read)") }
            if i % 40 == 39 {
                let gone = i - 20
                // Killed between the two, it is gone and not said to be.
                print("going \(gone)")
                history.forget(History.identity(for: url(gone)))
                history.flush()
                print("gone \(gone)")
            }
            if i % 100 == 99 {
                await history.take((0..<300).map { History.Place(url: URL(string: "https://brought.example/\(i)/\($0)")!, title: "Brought", count: 3, last: Date()) })
                history.flush()
                print("brought \(i)")
            }
            if i % 5 == 0 {
                history.flush()
                print("kept \(i) \(seen)")
                seen = 0
            }
            // Written by its own time too, not only by a flush.
            if i % 11 == 0 { try? await Task.sleep(for: .milliseconds(20)) }
        }
    }

    static func kill(rounds: Int) async {
        var gone: Set<Int> = [], going: Set<Int> = [], kept: Set<Int> = [], brought: Set<Int> = []
        var again = 0, next = 0, wrong = 0, largest = 0, early = 0
        for round in 0..<rounds {
            // Every few rounds a new one begun from 0.6.14's file.
            if round % 5 == 0 {
                Store.use("kill-\(round)")
                (gone, going, kept, brought, again) = ([], [], [], [], 0)
                let first = next
                let old = (0..<1_900).map { i -> [String: Any] in
                    ["url": url(first + i).absoluteString, "key": History.identity(for: url(first + i)), "title": title(first + i), "count": 1,
                     "last": Date().timeIntervalSinceReferenceDate - 90_000 + Double(i)]
                }
                try? JSONSerialization.data(withJSONObject: old).write(to: Store.file("history.json"))
                kept.formUnion(first..<first + 1_900)
                next += 2_000
            }
            let child = Process(), out = Pipe()
            child.executableURL = URL(fileURLWithPath: CommandLine.arguments[0])
            child.arguments = ["child", "\(next)"]
            child.environment = ProcessInfo.processInfo.environment.merging(["YEAR_STORE": Store.folder.lastPathComponent]) { $1 }
            child.standardOutput = out
            child.standardError = FileHandle.nullDevice
            try? child.run()
            let wait = Double.random(in: 0.01...(round % 5 == 0 ? 0.12 : 0.9))
            try? await Task.sleep(for: .seconds(wait))
            Foundation.kill(child.processIdentifier, SIGKILL)
            let said = String(decoding: out.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
            child.waitUntilExit()
            var last = next - 1, times = 0
            // A line cut off by the kill isn't said.
            for line in said.split(separator: "\n", omittingEmptySubsequences: false).dropLast() {
                let words = line.split(separator: " ")
                guard let what = words.first else { continue }
                if what == "kept", let i = Int(words[1]), let seen = Int(words[2]) { kept.formUnion(last + 1..<i + 1); last = i; times += seen }
                if what == "going", let i = Int(words[1]) { going.insert(i) }
                if what == "gone", let i = Int(words[1]) { gone.insert(i) }
                if what == "brought", let i = Int(words[1]) { brought.insert(i) }
            }
            if said.isEmpty { early += 1 }
            next = last + 3_000

            // The next launch.
            let history = History()
            let pages = await history.every()
            let keys = Set(pages.map(\.key)), byKey = Dictionary(pages.map { ($0.key, $0) }) { one, _ in one }
            func check(_ holds: Bool, _ what: @autoclosure () -> String) { if !holds { wrong += 1; print("round \(round): \(what())") } }
            check(keys.count == pages.count, "\(pages.count - keys.count) pages twice")
            let lost = kept.subtracting(going).filter { byKey[History.identity(for: url($0))] == nil }
            check(lost.isEmpty, "\(lost.count) pages lost, the first \(lost.min() ?? 0)")
            let doubled = kept.subtracting(gone).filter { (byKey[History.identity(for: url($0))]?.count ?? 1) != 1 }
            check(doubled.isEmpty, "\(doubled.count) pages counted twice")
            let back = gone.filter { byKey[History.identity(for: url($0))] != nil }
            check(back.isEmpty, "\(back.count) forgotten pages are back")
            let missing = brought.filter { i in !(0..<300).allSatisfy { keys.contains("https://brought.example/\(i)/\($0)") } }
            check(missing.isEmpty, "\(missing.count) batches in part")
            let seen = byKey["https://again.example/and-again"]?.count ?? 0
            check(seen >= again + times, "seen \(seen) times, not the \(again + times) said")
            again = seen
            history.long.close()
            check(sound(), "the file isn't sound")
            // Its words, in no file, once this launch has written it anew.
            for i in gone {
                let word = Data("-\(i)?from=list".utf8), named = Data("number \(i) ·".utf8)
                for file in (try? FileManager.default.contentsOfDirectory(at: Store.folder, includingPropertiesForKeys: nil)) ?? [] {
                    guard let bytes = try? Data(contentsOf: file) else { continue }
                    check(bytes.range(of: word) == nil && bytes.range(of: named) == nil, "forgotten page \(i) is still in \(file.lastPathComponent)")
                }
            }
            largest = max(largest, pages.count)
        }
        print("\(rounds) killed, \(early) of them before the history was read; up to \(largest) pages; \(wrong) wrong")
        exit(wrong == 0 ? 0 : 1)
    }

    static func sound() -> Bool {
        var db: OpaquePointer?, statement: OpaquePointer?
        defer { sqlite3_finalize(statement); sqlite3_close(db) }
        guard sqlite3_open(Store.file("history.sqlite").path, &db) == SQLITE_OK,
              sqlite3_prepare_v2(db, "PRAGMA integrity_check", -1, &statement, nil) == SQLITE_OK, sqlite3_step(statement) == SQLITE_ROW
        else { return false }
        return String(cString: sqlite3_column_text(statement, 0)) == "ok"
    }

    // MARK: - no room

    static func full(_ folder: String) async {
        setenv("SEARCH_HISTORY_TEST_ROOT", folder, 1)
        Store.use("full")
        let history = History()
        await history.ready()
        // The rest of the disk, but for a little.
        let ballast = URL(fileURLWithPath: folder).appendingPathComponent("ballast")
        FileManager.default.createFile(atPath: ballast.path, contents: nil)
        for i in 0..<200 { history.record(url(i), title: title(i)) }
        history.flush()
        if let file = try? FileHandle(forWritingTo: ballast) {
            while (try? file.write(contentsOf: Data(count: 64 << 10))) != nil {}
            while (try? file.write(contentsOf: Data(count: 512))) != nil {}
            try? file.close()
        }
        var longest = 0.0
        for i in 200..<4_000 {
            let start = DispatchTime.now()
            history.record(url(i), title: title(i))
            longest = max(longest, ms(start))
            if i % 400 == 0 { try? await Task.sleep(for: .milliseconds(350)) }
        }
        let start = DispatchTime.now()
        let full = await history.every()
        print("no room: \(full.count) of 4000 pages answered in \(ms(ms(start))); the longest visit held the main thread \(ms(longest))")
        let found = await history.page(HistoryQuery("number 3999"))
        print("no room: the last one found: \(found.traces.count == 1)")
        try? FileManager.default.removeItem(at: ballast)
        history.flush()
        history.long.close()
        let again = History()
        let after = await again.every()
        print("room again: \(after.count) of 4000 after a launch, sound: \(sound())")
        exit(full.count == 4_000 && after.count == 4_000 ? 0 : 1)
    }
    #endif

    // MARK: - measured

    /// Memory as Activity Monitor has it, now and at its most.
    static func memory() -> (now: Double, most: Double) {
        var info = rusage_info_v4()
        _ = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) { proc_pid_rusage(getpid(), RUSAGE_INFO_V4, $0) }
        }
        return (Double(info.ri_phys_footprint) / 1_048_576, Double(info.ri_lifetime_max_phys_footprint) / 1_048_576)
    }

    /// The main thread's own time on the processor.
    static func mainTime() -> Double {
        var info = thread_basic_info(), count = mach_msg_type_number_t(MemoryLayout<thread_basic_info>.size / MemoryLayout<natural_t>.size)
        let me = pthread_mach_thread_np(pthread_self())
        _ = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { thread_info(me, thread_flavor_t(THREAD_BASIC_INFO), $0, &count) }
        }
        return Double(info.user_time.seconds + info.system_time.seconds) * 1_000 + Double(info.user_time.microseconds + info.system_time.microseconds) / 1_000
    }

    /// The longest the main thread was held while `work` went on.
    static func held(_ work: () async -> Void) async -> Double {
        let watch = Task { @MainActor in
            var longest = 0.0
            while !Task.isCancelled {
                let start = DispatchTime.now()
                try? await Task.sleep(for: .milliseconds(1))
                longest = max(longest, ms(start) - 1)
            }
            return longest
        }
        await work()
        watch.cancel()
        return await watch.value
    }

    static func middle(_ values: [Double]) -> Double { values.sorted()[values.count / 2] }

    static func measure(_ pages: Int) async {
        // The files first, in one process, and each launch in its own.
        let now = Date().timeIntervalSinceReferenceDate
        #if BEFORE
        let history = History()
        for i in 0..<min(pages, 2_000) { history.take(url(i), title: title(i), count: 1 + i % 5, last: Date(timeIntervalSinceReferenceDate: now - Double(i) * 300)) }
        history.settle()
        history.flush()
        #else
        let history = History()
        await history.ready()
        let places = (0..<pages).map { History.Place(url: url($0), title: title($0), count: 1 + $0 % 5, last: Date(timeIntervalSinceReferenceDate: now - Double($0) * 300)) }
        let start = DispatchTime.now()
        let main = mainTime()
        let longest = await held { await history.take(places) }
        say("import of \(pages), until the sheet says done", ms(ms(start)))
        say("  main thread, longest it was held", ms(longest))
        say("  main thread, in all", ms(mainTime() - main))
        history.flush()
        history.long.close()
        #endif
        say("history.json", "\(size("history.json") / 1024) KB")
        say("history.sqlite", String(format: "%.1f MB", Double(size("history.sqlite")) / 1_048_576))
        #if BEFORE
        let runs = ["launch", "launch"]
        #else
        let runs = ["launch", "launch", "clear"]
        #endif
        for run in runs {
            let child = Process()
            child.executableURL = URL(fileURLWithPath: CommandLine.arguments[0])
            child.arguments = [run]
            try? child.run()
            child.waitUntilExit()
        }
    }

    #if !BEFORE
    /// All of it read for Export, and then cleared: a stretch, and the rest.
    static func clear() async {
        print("cleared")
        let bare = memory().now
        let history = History()
        await history.ready()
        _ = await history.page(HistoryQuery())
        var start = DispatchTime.now()
        let longest = await held { print("  every page, for Export: \(await history.every().count)") }
        say("  read, and the longest the main thread was held", "\(ms(ms(start))), \(ms(longest))")
        say("  memory at most", String(format: "%.1f MB", memory().most - bare))
        for (what, since) in [("the last 30 days forgotten", Date().addingTimeInterval(-30 * 86_400)), ("all of it cleared", nil)] {
            start = DispatchTime.now()
            if let since { history.forget(since: since) } else { history.forget() }
            let main = ms(start)
            let left = await history.counts([HistoryQuery()])[0]
            say(what + ", and asked again", "\(ms(ms(start)))  (\(left) left; main thread \(ms(main)))")
            start = DispatchTime.now()
            history.flush()
            say("  and out of every byte of the file", ms(ms(start)))
        }
        exit(0)
    }
    #endif

    /// One launch with what is there, and a look around.
    static func launch() async {
        print("a launch")
        let bare = memory().now, main = mainTime(), start = DispatchTime.now()
        let history = History()
        while !history.loaded { try? await Task.sleep(for: .microseconds(200)) }
        say("until the address field knows its places", ms(ms(start)))
        say("  main thread, in all", ms(mainTime() - main))
        #if !BEFORE
        let first = DispatchTime.now()
        let page = await history.page(HistoryQuery())
        say("first page of History, asked at once, with the laying in", ms(ms(first)))
        #endif
        try? await Task.sleep(for: .seconds(2))
        say("  main thread, in all, two seconds on", ms(mainTime() - main))
        say("memory for the history", String(format: "%.1f MB, at most %.1f", memory().now - bare, memory().most - bare))

        var keys: [Double] = []
        for _ in 0..<20 {
            for typed in ["l", "li", "lig", "light", "about", "about co", "about coffee", "site17", "zq", "zqx"] {
                let start = DispatchTime.now()
                _ = history.suggestions(for: typed)
                keys.append(ms(start))
            }
        }
        say("address field, one key: middle and worst", "\(ms(middle(keys))), \(ms(keys.max() ?? 0))")
        var visits: [Double] = []
        for i in 0..<300 {
            let start = DispatchTime.now()
            history.record(url(5_000_000 + i), title: title(i))
            visits.append(ms(start))
        }
        say("a visit, on the main thread", ms(middle(visits)))
        #if !BEFORE
        func took(_ what: String, _ work: () async -> Int) async {
            var times: [Double] = [], found = 0
            for _ in 0..<5 {
                let start = DispatchTime.now()
                found = await work()
                times.append(ms(start))
            }
            say(what, "\(ms(middle(times)))  (\(found))")
        }
        await took("first page again (400)") { await history.page(HistoryQuery()).traces.count }
        await took("the next page") { await history.page(HistoryQuery(), after: page.traces.last).traces.count }
        await took("one word, in many") { await history.page(HistoryQuery("coffee")).traces.count }
        await took("three words, in few") { await history.page(HistoryQuery("coffee site17 1007")).traces.count }
        await took("a word nobody has") { await history.page(HistoryQuery("zebra")).traces.count }
        await took("how many, in 12 stretches of time") { await history.counts((0..<12).map { HistoryQuery(since: Date().addingTimeInterval(-Double($0 + 1) * 86_400 * 30), until: Date().addingTimeInterval(-Double($0) * 86_400 * 30)) }).count }
        await took("the sites visited most") { await history.mostVisited(HistoryQuery()).count }
        let one = DispatchTime.now()
        history.record(url(6_000_000), title: "One more")
        history.flush()
        say("quitting right after a visit", ms(ms(one)))
        var forget = DispatchTime.now()
        history.forget(History.identity(for: url(50)))
        _ = await history.page(HistoryQuery())
        say("one line forgotten, and the page again", ms(ms(forget)))
        forget = DispatchTime.now()
        history.flush()
        say("  the file written anew, off the main thread", ms(ms(forget)))
        try? await Task.sleep(for: .seconds(1))
        say("memory with that: at most, and after", String(format: "%.1f MB, %.1f MB", memory().most - bare, memory().now - bare))
        #endif
        exit(0)
    }
}
