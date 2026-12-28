import Darwin
import WebKit

// A page holding a great deal of memory, let go sooner.
//
// Sleep waited the same half hour for every tab, whatever its page held. A
// Figma file with a few hundred images is seven to nine gigabytes in its
// page's process; two of them left out of sight took sixteen of a Mac's
// twenty-four, the rest of it went to swap, and macOS's own warning, the one
// thing that shortened the wait, came after the swap was full.
//
// So a page out of sight is weighed each time sleep looks: what its process
// holds, as Activity Monitor says it. One holding more than a twelfth of the
// Mac's memory waits five minutes rather than the wait chosen in Settings,
// and when macOS says memory is short the heaviest go first rather than the
// ones left longest. A twelfth is two gigabytes of twenty-four and a little
// over five of sixty-four: a Mac with room for the page keeps it.
enum Heavy {
    /// Away this long, a heavy page sleeps: the wait a memory warning gives
    /// every tab (Pressure.wait).
    static let wait: TimeInterval = 5 * 60

    /// Past this much held, a page is heavy: a twelfth of the Mac's memory,
    /// and never under a gigabyte, which an ordinary page can reach on a Mac
    /// with eight.
    static func line(memory: UInt64 = ProcessInfo.processInfo.physicalMemory) -> UInt64 {
        max(1 << 30, memory / 12)
    }

    /// A stand-in for `weight`, for the tests: a page's process can't be
    /// made to hold gigabytes there.
    @MainActor static var weighs: ((Tab) -> UInt64?)?

    /// What a tab's page holds, in bytes. Nil with no page, or none whose
    /// process can be asked. A process several pages share (a page and the
    /// ones its links opened) is counted once between them: letting one go
    /// gives back its part at most.
    @MainActor
    static func weight(of tab: Tab) -> UInt64? {
        held(by: tab).map { $0.bytes / UInt64($0.others + 1) }
    }

    /// What the process of a tab's page holds, whole, and how many other pages
    /// are in it. Not a page its tab let go of, whose view stays a moment more
    /// (as in PageLimit).
    @MainActor
    private static func held(by tab: Tab) -> (bytes: UInt64, others: Int)? {
        if let weighs { return weighs(tab).map { ($0, 0) } }
        guard let web = tab.built, let pid = Stuck.process(of: web), let bytes = footprint(pid) else { return nil }
        let others = Web.pages.allObjects.filter { $0 !== web && $0.navigationDelegate != nil && Stuck.process(of: $0) == pid }
        return (bytes, others.count)
    }

    /// The line a tab's menu has for what its page holds, so nobody has to
    /// guess in Activity Monitor which tab is which: "Holds 640 MB". Worked
    /// out as the menu opens, so it costs nothing at rest. Nothing for a tab
    /// asleep, never loaded or with no page.
    @MainActor
    static func menuLine(for tab: Tab) -> String? {
        linesAsked += 1
        // A blank tab has a page view too, warm for where it goes.
        guard !tab.isBlank, tab.built != nil, let held = held(by: tab) else { return nil }
        return line(for: held.bytes, others: held.others)
    }

    /// How often a menu asked, for the bench: never but as one opens.
    @MainActor private(set) static var linesAsked = 0

    /// The whole process's number, as Activity Monitor has it, and so with how
    /// many tabs it is shared: putting one of them to sleep gives back a part
    /// at most. In whole megabytes, two decimals from a gigabyte on.
    static func line(for bytes: UInt64, others: Int) -> String {
        let whole = Int64((Double(bytes) / Double(1 << 20)).rounded()) << 20
        let said = "Holds \(whole.formatted(.byteCount(style: .memory)))"
        switch others {
        case 0: return said
        case 1: return "\(said), shared with another tab"
        default: return "\(said), shared with \(others) tabs"
        }
    }

    /// What a process holds, as Activity Monitor's Memory says it: what it
    /// has written to, in memory, compressed or swapped, and the graphics
    /// surfaces it owns. One kernel call.
    static func footprint(_ pid: pid_t) -> UInt64? {
        var usage = rusage_info_v2()
        let read = withUnsafeMutablePointer(to: &usage) {
            $0.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) {
                proc_pid_rusage(pid, RUSAGE_INFO_V2, $0)
            }
        }
        return read == 0 ? usage.ri_phys_footprint : nil
    }
}

/// How short of memory macOS says the Mac is.
enum Pressure: Int32 {
    case normal = 1, warning = 2, critical = 4

    /// As it is now, asked of the kernel. The memory pressure source only
    /// says when it changes: a warning that lasted an hour shortened the
    /// wait once, for the tabs idle at that moment, and every look after it
    /// went back to the wait chosen in Settings.
    static var now: Pressure {
        var level: Int32 = 0
        var size = MemoryLayout<Int32>.size
        guard sysctlbyname("kern.memorystatus_vm_pressure_level", &level, &size, nil, 0) == 0 else { return .normal }
        return Pressure(rawValue: level) ?? .normal
    }

    /// The longest a tab waits to sleep while it lasts: five minutes on a
    /// warning, nothing when it is critical. Nil with memory to spare.
    var wait: TimeInterval? {
        switch self {
        case .normal: return nil
        case .warning: return 5 * 60
        case .critical: return 0
        }
    }
}
