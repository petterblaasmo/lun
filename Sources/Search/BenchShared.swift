import AppKit

// The bench (Bench.swift) is how the tests drive a hidden Lun: it can press
// any key, read any page and say a window is in full screen. So it is in dev
// builds only, and never in the app people download. BENCH is set by
// Package.swift for a debug build, and by build.sh for a dev build made as a
// release is.
//
// This file is in every build. First what the app itself needs of the bench,
// then, for a build without one, a stand-in for each name the rest of the app
// calls: it does nothing, and nothing is left of it once compiled. Something
// more of the bench used outside it needs one too, or an #if BENCH of its own
// (BenchOutOfReleaseTests says which).

extension Bench {
    /// The key code of a letter on a US keyboard, which is what WebKit reads
    /// alongside the characters; anything else goes as the space bar's.
    static func keyCode(for character: Character) -> UInt16 {
        let codes: [Character: UInt16] = [
            "a": 0, "s": 1, "d": 2, "f": 3, "h": 4, "g": 5, "z": 6, "x": 7, "c": 8, "v": 9,
            "b": 11, "q": 12, "w": 13, "e": 14, "r": 15, "y": 16, "t": 17, "o": 31, "u": 32,
            "i": 34, "p": 35, "l": 37, "j": 38, "k": 40, "n": 45, "m": 46,
        ]
        return codes[Character(character.lowercased())] ?? 49
    }
}

extension Tab {
    /// Its id as scripts and agents are given it (Bench.short).
    var shortID: String { String(id.uuidString.prefix(8)).lowercased() }
}

#if !BENCH
@MainActor
enum Bench {
    @inline(__always) static func short(_ tab: Tab) -> String { tab.shortID }
    @inline(__always) static func count(_ name: String) {}
    @inline(__always) static func rowAppeared(_ id: Tab.ID, hover: (Bool) -> Void) {}
    @inline(__always) static func rowDisappeared(_ id: Tab.ID) {}
    @inline(__always) static func barLaid(_ id: Bookmark.ID, _ frame: CGRect) {}
    @inline(__always) static func barHides(_ browser: Browser, _ hidden: [Bookmark]) {}
    @inline(__always) static func keepOff(_ window: NSWindow) {}
    static var foldCovers: Int { get { 0 } set {} }
    /// Never posted here.
    static let edgeHeld = Notification.Name("search.bench.edgeHeld")
    /// For the verbs kept in files of their own.
    @inline(__always) static func addressField(in view: NSView?) -> NSTextField? { nil }
}

@MainActor
enum BenchSeams {
    static var pointer: NSPoint? { nil }
    @inline(__always) static func parking(of window: NSWindow) -> Bool? { nil }
}
#endif
