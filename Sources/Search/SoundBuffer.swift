import WebKit

/// The sound a page keeps ready ahead of the speakers, kept as short as the
/// Mac has it, so that a video's picture goes on as its speed changes (#1803).
///
/// WebKit asks for a long one, 4096 samples, to wake the Mac less often
/// while a video plays, and with it the picture stood still at each change
/// of speed: 0.28 s from 1× to 2×, 0.2 s for a step of 0.1, 0.9 s or more for
/// five steps in a row (macOS 26.6, Tests/video_speed_gaps.py). Without it,
/// two to four frames. No switch: every page is made so.
enum SoundBuffer {
    /// For every configuration as it starts: Web.configuration (tabs, peeks,
    /// little windows, a website in the side panel) and an extension's pages
    /// (Extensions). A window a page opens is handed its opener's preferences.
    ///
    /// The setter is outside the public framework, so it is asked first, and
    /// a WebKit without it is left alone.
    static func keepShort(_ preferences: WKPreferences) {
        let set = NSSelectorFromString("_setLowPowerVideoAudioBufferSizeEnabled:")
        guard preferences.responds(to: set) else { return }
        typealias Setter = @convention(c) (AnyObject, Selector, Bool) -> Void
        unsafeBitCast(preferences.method(for: set), to: Setter.self)(preferences, set, false)
    }

    /// Whether WebKit asks for the long one, nil where it has no such
    /// setting. For the tests.
    static func isLong(_ preferences: WKPreferences) -> Bool? {
        let get = NSSelectorFromString("_lowPowerVideoAudioBufferSizeEnabled")
        guard preferences.responds(to: get) else { return nil }
        typealias Getter = @convention(c) (AnyObject, Selector) -> Bool
        return unsafeBitCast(preferences.method(for: get), to: Getter.self)(preferences, get)
    }
}
