import AppKit
import Foundation
import XCTest
import NoWindows
@testable import Search

/// The unit tests' world: one for the whole run, in a temporary folder, and
/// gone when the run ends.
///
/// Store.world and Store.folder are read once, so every test of a run lives
/// in whichever world was asked for first — the run is one world however
/// many test classes name their own. It used to be a folder under
/// ~/Library/Application Support, "Lun (<first class>-<pid>)", left
/// behind by every run. And since no test brings back last launch's windows,
/// the run never left "launching": each Browsers.save() wrote the windows
/// open and then everything already in windows.json again (see
/// Browsers.save), so the file doubled up from save to save — 42,970 records
/// of 19 windows, 8 MB rewritten on every change, a test that takes 2 s
/// alone taking 30 min, and every other write behind it on the Disk queue
/// late enough to fail tests that read a file back.
///
/// Every test class that needs the world calls `TestWorld.enter()` in its
/// class setUp, in place of setting SEARCH_PROBE itself.
///
/// The world is one, but each test starts in it as the first did (see
/// `reset`): what a test leaves behind in the settings, the session files
/// or the pins is not there for the next.
enum TestWorld {
    /// Where the run's home is: Store.folder is under it. In /tmp rather
    /// than the per-user temporary folder, whose long path would put the
    /// agent socket (Agent/agent.sock in Store.folder) past the 104 bytes a
    /// Unix socket's path can have.
    static let home = URL(fileURLWithPath: "/tmp/search-unit-\(getpid())", isDirectory: true)
    nonisolated(unsafe) private static var entered = false
    /// The spaces the run started with (see `reset`).
    nonisolated(unsafe) private static var spacesAtStart: [Space] = []

    static func enter() {
        // Never a window on the person's screen (Tests/NoWindows). Already
        // in place since the bundle loaded; named here so it stays linked.
        NoWindowsInstall()
        guard !entered else { return }
        entered = true
        // Before anything reads Store: its folder is under this home, never
        // the person's own Library.
        try? FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
        setenv("CFFIXED_USER_HOME", home.path, 1)
        setenv("SEARCH_PROBE", "unit-\(getpid())", 1)
        precondition(Store.testing && Store.folder.resolvingSymlinksInPath().path
                        .hasPrefix(home.resolvingSymlinksInPath().path + "/"),
                     "the unit tests' world must be in \(home.path), not \(Store.folder.path)")
        MainActor.assumeIsolated {
            // A clean windows.json, and last launch's windows brought back —
            // none — so saving writes the windows open and nothing more.
            try? FileManager.default.removeItem(at: Store.file("windows.json"))
            Browsers.restoreOnce()
            // Someone who knows what ⌘S does: its line, said once ever, would
            // be up in whichever test folds first (FoldToldTests).
            Store.settings.set(true, forKey: Browser.foldTold)
            KeptSettings.take()
            spacesAtStart = Spaces.read()
            settleShield()
        }
        XCTestObservationCenter.shared.addTestObserver(Cleanup.shared)
    }

    /// Shield's block list ready, or given up on, before the first test, as
    /// it is a second into a launch. The world is new each run, so the list
    /// is compiled afresh, and until it is a tab's load waits (Tab.go). A
    /// test that loaded its own page into a tab it had just opened had that
    /// page replaced by the tab's own once the list was ready: the first
    /// such test of a run (FindStageTests alone, PDFExportTests in the P–R
    /// part) never saw its page (issue 98).
    @MainActor
    private static func settleShield() {
        var settled = false
        Shield.shared.compile()
        Shield.shared.whenReady { settled = true }
        let end = Date().addingTimeInterval(30)
        while !settled, Date() < end {
            RunLoop.main.run(mode: .default, before: Date().addingTimeInterval(0.01))
        }
    }

    /// Before each test: the world as the run found it, where a test can
    /// leave it otherwise and the next can tell (issue 98).
    ///
    /// - The settings, every one (KeptSettings).
    /// - The session files. A test's window is the first of its profile, so
    ///   its tabs are the profile's session files, and the next test's window
    ///   opened with them: five tabs asked for, nineteen in the row.
    /// - The pins, which every window of a space shows.
    /// - The Archive, which every tab a test closes goes into.
    /// - The windows closed, for ⇧⌘T, and their file.
    /// - The spaces: spaces.json and Spaces.known. A test that wrote a
    ///   space before the home (ProfilesTests) had the next test's window
    ///   open in that space.
    /// - The copies of all of them (Backups).
    /// - What is remembered of a list that didn't read: held for the rest of
    ///   the run (Store.held), and to be told to the sync (Store.misread).
    ///
    /// TEST_LEAKS=1 prints what each test had left changed, by name.
    @MainActor
    static func reset(after last: String?) {
        // The Mac's text size as every test starts with it: the default.
        MacTextSize.testSize = nil
        var left = KeptSettings.putBack().map { "setting \($0)" }
        // An agent's Lab or room left up by the last test, put away: the
        // next one's "nothing shown" checks count them, though they are
        // off every screen in a test world.
        if AgentLab.shared.isOpen {
            AgentLab.shared.close()
            left.append("agent lab")
        }
        if PageRoom.headless.window?.isVisible == true {
            PageRoom.headless.window?.orderOut(nil)
            left.append("agents' room")
        }
        if !Archive.of(Profile.personalID).tabs.isEmpty {
            Archive.of(Profile.personalID).clear()
            left.append("archive")
        }
        Disk.drain()
        Store.holdNothing()
        Store.misread = []
        let folder = Store.folder
        for name in (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
        where name.hasPrefix("session") && name.hasSuffix(".json") {
            try? FileManager.default.removeItem(at: folder.appendingPathComponent(name))
            left.append(name)
        }
        for space in Array(Pins.bySpace.keys) {
            Pins.forget(space)
            left.append("pins")
        }
        for profile in Set(Browsers.closed.map(\.profile)) {
            Browsers.forgetClosed(of: profile, since: .distantPast)
            left.append("closed windows")
        }
        // After the settings: how spaces.json reads depends on them.
        let startKnown = Dictionary(spacesAtStart.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        if Spaces.read() != spacesAtStart || Spaces.known != startKnown {
            Spaces.write(spacesAtStart)
            left.append("spaces")
        }
        Disk.drain()
        // And the copies of all of these, which a file that doesn't read
        // goes back to: another test's lists.
        Backups.tidying.sync {}
        try? FileManager.default.removeItem(at: Backups.own.folder)
        if let last, !left.isEmpty, ProcessInfo.processInfo.environment["TEST_LEAKS"] != nil {
            print("LEFT by \(last): \(left.joined(separator: ", "))")
        }
    }

    /// The world removed once the run is over: its folder, and its settings,
    /// which macOS keeps in ~/Library/Preferences whatever the home.
    private final class Cleanup: NSObject, XCTestObservation {
        static let shared = Cleanup()
        private var last: String?

        func testCaseWillStart(_ testCase: XCTestCase) {
            MainActor.assumeIsolated { TestWorld.reset(after: last) }
        }

        func testCaseDidFinish(_ testCase: XCTestCase) {
            last = testCase.name
        }

        func testBundleDidFinish(_ testBundle: Bundle) {
            Disk.drain()
            try? FileManager.default.removeItem(at: home)
            if let world = Store.world {
                let suite = "com.lunbrowser.lun.test.\(world)"
                UserDefaults.standard.removePersistentDomain(forName: suite)
                CFPreferencesAppSynchronize(suite as CFString)
                // The emptied file too, from the real home: this run's own.
                if let entry = getpwuid(getuid()), let dir = entry.pointee.pw_dir {
                    let plist = URL(fileURLWithPath: String(cString: dir))
                        .appendingPathComponent("Library/Preferences/\(suite).plist")
                    try? FileManager.default.removeItem(at: plist)
                }
            }
        }
    }
}
