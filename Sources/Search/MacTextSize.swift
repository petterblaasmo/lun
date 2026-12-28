import AppKit

// The text size set for the whole Mac: System Settings › Accessibility ›
// Display › Text size, macOS 14 and later. Larger than its default, the
// column has its taller rows and larger titles (Preferences.roomyTabs):
// Lun has no switch for it.
//
// macOS has no public way to ask for it. The setting is kept in
// com.apple.universalaccess under "FontSizeCategory", a dictionary with
// "global" and an entry for each app given a size of its own, and that is
// what is read first. NSApplication on macOS 26 answers
// preferredContentSizeCategory too, but only Apple's own listed apps are
// told the size that way: in any other it stays at the default however far
// the slider is moved. So its answer counts only where the dictionary says
// nothing. Anything missing, refused or not understood is the default, the
// column as it always was.

/// The sizes on the slider, smallest first.
enum MacTextSize: Int, CaseIterable, Comparable {
    case xxxSmall, xxSmall, xSmall, small
    /// The Mac's own default, and the notch beside it called M: 13 points,
    /// what a tab's title is set in already. macOS counts the two as one.
    case standard
    /// 14 points, and up.
    case large, xLarge, xxLarge, xxxLarge
    case accessibility1, accessibility2, accessibility3, accessibility4, accessibility5

    static func < (one: MacTextSize, other: MacTextSize) -> Bool { one.rawValue < other.rawValue }

    /// Whether text is asked for larger than the Mac has it by default.
    var isLarger: Bool { self > .standard }

    // MARK: - reading a word for it

    /// The size a word stands for, or nil for one that is no size of its own
    /// (UseGlobal, Custom) or that this build doesn't know.
    ///
    /// There are two ladders of words, and the same letters are not the same
    /// size on both. The dictionary's are short, and its L is a step up from
    /// the default; the long ones, as an app is told them, call the default
    /// itself …CategoryL. Which stands for which is as macOS 26's own
    /// Accessibility settings have it.
    init?(word: String) {
        let word = word.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        let known: MacTextSize?
        if word.hasPrefix(Self.long) {
            known = Self.told[String(word.dropFirst(Self.long.count))]
        } else {
            // The five largest are written without the long form's beginning
            // too, and mean the same with it or not.
            known = Self.kept[word] ?? (word.hasPrefix("ACCESSIBILITY") ? Self.told[word] : nil)
        }
        guard let known else { return nil }
        self = known
    }

    private static let long = "UICTCONTENTSIZECATEGORY"

    /// The dictionary's words.
    private static let kept: [String: MacTextSize] = [
        "XXXS": .xxxSmall, "XXS": .xxSmall, "XS": .xSmall, "S": .small,
        "DEFAULT": .standard, "M": .standard,
        "L": .large, "XL": .xLarge, "XXL": .xxLarge, "XXXL": .xxxLarge,
        "AX1": .accessibility1, "AX2": .accessibility2, "AX3": .accessibility3,
        "AX4": .accessibility4, "AX5": .accessibility5,
    ]

    /// What follows UICTContentSizeCategory in the words an app is told.
    private static let told: [String: MacTextSize] = [
        "XS": .xxSmall, "S": .xSmall, "M": .small,
        "L": .standard,
        "XL": .large, "XXL": .xLarge, "XXXL": .xxLarge,
        "ACCESSIBILITYM": .accessibility1, "ACCESSIBILITYL": .accessibility2, "ACCESSIBILITYXL": .accessibility3,
        "ACCESSIBILITYXXL": .accessibility4, "ACCESSIBILITYXXXL": .accessibility5,
    ]

    /// The size, from what the Mac keeps and what the app was told: an entry
    /// for this app before the one for every app, and either before the word
    /// NSApplication has.
    static func read(kept sizes: [String: Any]?, app: String?, told: String?) -> MacTextSize {
        func entry(_ name: String) -> MacTextSize? { (sizes?[name] as? String).flatMap(MacTextSize.init(word:)) }
        return app.flatMap(entry) ?? entry("global") ?? told.flatMap(MacTextSize.init(word:)) ?? .standard
    }

    // MARK: - this Mac's

    /// A test run's stand-in for the Mac's text size. Without one a test run
    /// has the default: it never looks at the Mac it runs on, so its rows
    /// are the same height on everyone's.
    nonisolated(unsafe) static var testSize: MacTextSize?

    /// The size as it is set now. Asked for at launch and when it may have
    /// changed (follow), never by a row or a draw.
    @MainActor static var now: MacTextSize {
        guard !Store.testing else { return testSize ?? .standard }
        // Asked of the preferences daemon each time: a UserDefaults of the
        // domain would do as well, but is one more object to keep.
        let sizes = CFPreferencesCopyValue("FontSizeCategory" as CFString, "com.apple.universalaccess" as CFString,
                                           kCFPreferencesCurrentUser, kCFPreferencesAnyHost) as? [String: Any]
        return read(kept: sizes, app: Bundle.main.bundleIdentifier, told: appWord)
    }

    /// NSApplication's own word, on a macOS where it has one. Not in the
    /// headers, so asked for only where it answers.
    @MainActor private static var appWord: String? {
        let asked = NSSelectorFromString("preferredContentSizeCategory")
        // Nil this early in a launch, should the settings be read before the
        // application is made.
        guard let app: NSApplication = NSApp, app.responds(to: asked) else { return nil }
        return app.perform(asked)?.takeUnretainedValue() as? String
    }

    /// Calls `look` whenever the size may have changed, for as long as the
    /// app runs. Never in a test run.
    @MainActor static func follow(_ look: @escaping @MainActor () -> Void) {
        guard !Store.testing, watch == nil else { return }
        watch = Watch(look)
    }

    /// System Settings at Accessibility › Display, where the size is set.
    @MainActor static func openSettings() {
        guard !Store.testing,
              let place = URL(string: "x-apple.systempreferences:com.apple.preference.universalaccess?Seeing_Display")
        else { return }
        NSWorkspace.shared.open(place)
    }

    @MainActor private static var watch: Watch?

    @MainActor private final class Watch: NSObject {
        private let look: @MainActor () -> Void

        init(_ look: @escaping @MainActor () -> Void) {
            self.look = look
            super.init()
            // Said by System Settings to every app while the slider moves.
            // Delivered at once: Lun is behind System Settings just then, and
            // would otherwise hear it only once it is in front.
            DistributedNotificationCenter.default().addObserver(
                self, selector: #selector(moved), name: .init("ApplePreferredContentSizeCategoryChangedNotification"),
                object: nil, suspensionBehavior: .deliverImmediately)
            // AppKit's own word for it, for a macOS that tells every app; and
            // Lun coming to the front, should neither have been heard.
            for name in [Notification.Name("NSApplicationPreferredContentSizeCategoryDidChangeNotification"),
                         NSApplication.didBecomeActiveNotification] {
                NotificationCenter.default.addObserver(self, selector: #selector(moved), name: name, object: nil)
            }
        }

        /// Looked at now and once more in a moment: the word may be out
        /// before the size it is about can be read. A look costs about a
        /// millionth of a second.
        @objc private func moved() {
            look()
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [look] in look() }
        }
    }
}
