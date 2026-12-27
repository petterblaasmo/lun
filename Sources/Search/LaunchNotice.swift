import SwiftUI

// What the last launches have to say for themselves, in the one place that
// is seen and in nobody's way: a card at the foot of the column, over
// "Update ready"'s, or a pill by the tabs across the top. A crash is offered
// here once, with its report a press away (CrashReport.swift), and so is why
// this launch loaded nothing by itself (LaunchMark.swift). It stays until it
// is answered or put away: nothing here fades before it is read, comes over
// a page or takes the keys.

@MainActor
final class LaunchNotice: ObservableObject {
    static let shared = LaunchNotice()

    enum Kind: Equatable {
        case careful
        case crashed

        var line: String {
            switch self {
            case .careful: return "Lun closed twice while opening. Your tabs are asleep, and extensions are off this time."
            case .crashed: return "Lun closed unexpectedly last time."
            }
        }

        /// By the tabs, where there is room for a few words.
        var short: String { self == .careful ? "Tabs kept asleep" : "Lun closed unexpectedly" }

        var button: String { self == .careful ? "Bring Tabs Back" : "See the Report" }
        /// Where the column has no room for that.
        var least: String { self == .careful ? "Bring Back" : "See It" }

        var tip: String {
            switch self {
            case .careful: return "\(line) Click to go back to the tab you were on."
            case .crashed: return "\(line) Click to read the report, and send it if you like."
            }
        }
    }

    @Published private(set) var careful = false
    @Published private(set) var crash: CrashReport? {
        didSet { note() }
    }

    /// One at a time: how this launch came up first, as it is about the tabs.
    var shown: Kind? { careful ? .careful : crash == nil ? nil : .crashed }

    func act() {
        switch shown {
        case .careful:
            careful = false
            Browsers.all.forEach { $0.bringBackHeld() }
            note()
        case .crashed:
            // Read and closed without a word, it is still there to go back to.
            crash?.report(chip: Machine.chip).show { [weak self] in self?.crash = nil }
        case nil:
            break
        }
    }

    func putAway() {
        if careful { careful = false; note() } else { crash = nil }
    }

    /// The crash is on screen now: it has been offered, and isn't again.
    private func note() {
        if shown == .crashed, let crash { Launch.offered(crash.when) }
    }

    /// At the end of a launch: what it was, and then, once the window is up
    /// and off the main thread, a crash since the launch before it. Opened
    /// again at once, Lun can be there before macOS has written the report,
    /// so it is looked for once more a while later.
    func look() {
        careful = Launch.careful
        guard let folder = Crashes.folder, let since = Launch.mark.since(previous: Launch.previous) else { return }
        Links.onceShown { self.look(in: folder, since: since, after: 2, again: 30) }
    }

    private func look(in folder: URL, since: Date, after wait: TimeInterval, again: TimeInterval?) {
        let process = ProcessInfo.processInfo.processName
        let bundle = Bundle.main.bundleIdentifier ?? Store.ownIdentifier
        let log = Store.file("crash.log")
        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + wait) {
            let found = Crashes.newest(in: folder, since: since, process: process, bundle: bundle, names: Machine.names, log: log)
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    if let found { self.crash = found } else if let again { self.look(in: folder, since: since, after: again, again: nil) }
                }
            }
        }
    }

    /// As a launch would have it, for a test.
    func setForTest(careful: Bool = false, crash: CrashReport? = nil) {
        self.careful = careful
        self.crash = crash
    }
}

/// At the foot of the column: the words over as many lines as they need, ×
/// beside them, and the one thing to do about it. In a column of icons, a
/// mark that does that thing.
struct LaunchNoticeRow: View {
    @ObservedObject var prefs: Preferences
    let icons: Bool
    @Environment(\.greys) private var greys
    @ObservedObject private var notice = LaunchNotice.shared

    var body: some View {
        if let shown = notice.shown {
            if icons {
                IconButton("exclamationmark.circle", label: shown.line, glyph: 13, weight: .regular, size: 28, hit: 28,
                           wash: greys.hover, tip: shown.tip) { notice.act() }
                    .frame(maxWidth: .infinity)
                    .contextMenu { choices(shown) }
            } else {
                card(shown)
            }
        }
    }

    private func card(_ shown: LaunchNotice.Kind) -> some View {
        let shape = RoundedRectangle(cornerRadius: Radius.card, style: .continuous)
        return VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top, spacing: 6) {
                Text(shown.line)
                    .font(.system(size: prefs.sideTitle))
                    .foregroundStyle(Palette.soft)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                IconButton("xmark", label: "Put Away", glyph: 8, weight: .semibold, size: 15, hit: 22, round: true,
                           wash: Palette.fill) { notice.putAway() }
            }
            ViewThatFits(in: .horizontal) {
                CardButton(title: shown.button) { notice.act() }
                CardButton(title: shown.least) { notice.act() }
            }
        }
        .padding(.leading, 10)
        .padding(.trailing, 6)
        .padding(.vertical, 8)
        .overlay(shape.strokeBorder(Palette.hairline, lineWidth: 1))
        .contentShape(shape)
        .contextMenu { choices(shown) }
        .accessibilityElement(children: .contain)
    }

    @ViewBuilder private func choices(_ shown: LaunchNotice.Kind) -> some View {
        Button(shown.button) { notice.act() }
        Button("Put Away") { notice.putAway() }
    }
}

/// With the tabs across the top: a pill at the far end of the strip, as
/// "Update ready" is, with its own ×.
struct LaunchNoticePill: View {
    @ObservedObject private var notice = LaunchNotice.shared
    @State private var hovering = false

    var body: some View {
        if let shown = notice.shown {
            HStack(spacing: 2) {
                Button { notice.act() } label: {
                    Text(shown.short)
                        .font(.system(size: 12, weight: .medium))
                        .lineLimit(1)
                        .foregroundStyle(hovering ? Palette.ink : Palette.soft)
                        .padding(.leading, 8)
                        .padding(.vertical, 3)
                        .contentShape(Rectangle())
                }
                .buttonStyle(Gives(to: 0.95))
                .focusable(false)
                .hovers($hovering)
                .help(shown.tip)
                .accessibilityLabel(shown.line)
                .accessibilityHint(shown.button)
                IconButton("xmark", label: "Put Away", glyph: 8, weight: .semibold, size: 15, hit: 22, round: true,
                           wash: Palette.fill) { notice.putAway() }
                    .padding(.trailing, 4)
            }
            .background(Palette.ground.opacity(hovering ? 1 : 0.6), in: Capsule())
            .overlay(Capsule().strokeBorder(Palette.hairline, lineWidth: 1))
            .fixedSize()
            .contextMenu {
                Button(shown.button) { notice.act() }
                Button("Put Away") { notice.putAway() }
            }
            .animation(Motion.quick, value: hovering)
        }
    }
}
