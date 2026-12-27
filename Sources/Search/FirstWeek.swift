import SwiftUI

// One line under the places ⌘T lists, for the first seven days.
//
// The welcome says four things and is gone, and what else Lun does is found
// by accident. So a new Lun says one thing a day where someone already
// looks: under the last rows of ⌘T's list before anything is typed, in the
// quiet ink, never picked and never what Return takes. Only something not
// used yet, only while it could be used on the page in front, and gone for
// good once it has been, or once its cross is pressed.
//
// The week starts as the welcome is finished, which only a new install does
// (Preferences.welcomed): one from before has no such day and never sees
// any of it. What is kept is that day, the names of what is done with, and
// which line was today's. Nothing is counted, and nothing leaves the Mac.
@MainActor
final class FirstWeek {
    static let shared = FirstWeek(store: Store.settings)

    /// What there is to say, in the order it is said. Groups and Boost
    /// first: the welcome has just taught the other three.
    enum Tip: String, CaseIterable {
        case groups, boost, peek, split, fold

        var symbol: String {
            switch self {
            case .groups: return "folder"
            case .boost: return "paintbrush"
            case .peek: return "eye"
            case .split: return "rectangle.split.2x1"
            case .fold: return "sidebar.left"
            }
        }

        /// What it is for.
        var words: String {
            switch self {
            case .groups: return "Keep tabs that belong together in a group"
            case .boost: return "Give this site your own colours and font"
            case .peek: return "Look at a link without leaving the page"
            case .split: return "See two pages side by side"
            case .fold: return "Hide the tabs, and bring them back"
            }
        }

        /// The menu command that does it, if one does.
        var command: String? {
            switch self {
            case .boost: return "view.style"
            case .split: return "tabs.split"
            case .fold: return "view.fold"
            case .groups, .peek: return nil
            }
        }

        /// How, at the row's end, where a row for a command has its key: the
        /// command's as it stands, or the click.
        @MainActor var how: String {
            switch self {
            case .groups: return "Right-click a tab"
            case .boost: return command.flatMap { ShortcutStore.shared.display($0) } ?? "In the View menu"
            case .peek: return "⇧-click it"
            case .split: return "⌥-click a tab"
            case .fold: return command.flatMap { ShortcutStore.shared.display($0) } ?? "In the View menu"
            }
        }

        /// The same, read out.
        @MainActor var spoken: String { "\(words). \(FirstWeek.read(how))" }
    }

    /// A click's sign as a word, for VoiceOver, which reads ⇧ as an arrow.
    nonisolated static func read(_ how: String) -> String {
        how.replacingOccurrences(of: "⇧-", with: "Shift-").replacingOccurrences(of: "⌥-", with: "Option-")
    }

    nonisolated static let sinceKey = "firstweek.since"
    nonisolated static let doneKey = "firstweek.done"
    nonisolated static let todayKey = "firstweek.today"
    nonisolated static let length: TimeInterval = 7 * 24 * 60 * 60

    private let store: UserDefaults
    private let calendar: Calendar
    private let now: () -> Date

    /// When the welcome was finished; nil on an install from before.
    private(set) var since: Date?
    /// Used, or told to go: never said again.
    private(set) var done: Set<String>
    /// The last one said, and when: one a day.
    private var last: (tip: Tip, day: Date)?

    init(store: UserDefaults, calendar: Calendar = .current, now: @escaping () -> Date = Date.init) {
        self.store = store
        self.calendar = calendar
        self.now = now
        since = store.object(forKey: Self.sinceKey) as? Date
        done = Set(store.stringArray(forKey: Self.doneKey) ?? [])
        if let kept = store.dictionary(forKey: Self.todayKey), let tip = (kept["tip"] as? String).flatMap(Tip.init),
           let day = kept["day"] as? Date { last = (tip, day) }
    }

    /// The welcome is finished (Preferences.welcomed): the week starts, once.
    func begin() {
        guard since == nil else { return }
        since = now()
        store.set(since, forKey: Self.sinceKey)
    }

    var running: Bool {
        guard let since else { return false }
        return (0..<Self.length).contains(now().timeIntervalSince(since))
    }

    /// Something of it was used, wherever that starts, or its cross was
    /// pressed. Nothing is written down but in the first week.
    func used(_ tip: Tip) {
        guard running, done.insert(tip.rawValue).inserted else { return }
        store.set(done.sorted(), forKey: Self.doneKey)
    }

    /// Today's line, if there is one to say: `fits` is whether it could be
    /// done here and now. The same one all day, then the next in turn, and
    /// round again for those passed over. Once today's is used or told to
    /// go, nothing takes its place until tomorrow.
    func today(where fits: (Tip) -> Bool) -> Tip? {
        guard running else { return nil }
        func open(_ tip: Tip) -> Bool { !done.contains(tip.rawValue) && fits(tip) }
        if let last, calendar.isDate(last.day, inSameDayAs: now()) { return open(last.tip) ? last.tip : nil }
        let all = Tip.allCases
        let from = last.flatMap { all.firstIndex(of: $0.tip) }.map { $0 + 1 } ?? 0
        guard let next = all.indices.map({ all[(from + $0) % all.count] }).first(where: { open($0) }) else { return nil }
        let day = now()
        last = (next, day)
        store.set(["tip": next.rawValue, "day": day], forKey: Self.todayKey)
        return next
    }

    /// As before the welcome, for a test.
    func forget() {
        (since, done, last) = (nil, [], nil)
        for key in [Self.sinceKey, Self.doneKey, Self.todayKey] { store.removeObject(forKey: key) }
    }
}

extension Browser {
    /// The line under what the field lists before anything is typed (see
    /// guess()). Under a list or not at all: a page of its own to say it on
    /// would be no quieter than the welcome. Not under the address line's
    /// field, which has no room for it, nor over a private page.
    func weekTip() -> FirstWeek.Tip? {
        guard !offers.isEmpty, !editingInline, active?.shy != true else { return nil }
        return FirstWeek.shared.today { fits($0) }
    }

    /// Whether there is anything here to do it with.
    private func fits(_ tip: FirstWeek.Tip) -> Bool {
        switch tip {
        case .groups:
            guard prefs.usesTabGroups, let page = active, page.isWeb, page.pin == nil, page.groupID == nil else { return false }
            return tabs.filter { $0.isWeb && $0.pin == nil && $0.groupID == nil }.count > 2
        case .boost: return BoostDoor.host(for: active) != nil
        case .peek: return prefs.peeksLinks && active?.isWeb == true
        case .split: return prefs.splitView && activeSplit == nil && active?.isWeb == true && tabs.count > 1
        case .fold: return !folded
        }
    }

    /// Whether choosing its line does it, or only the click it names can.
    static func takes(_ tip: FirstWeek.Tip) -> Bool { tip != .peek }

    /// Its line, chosen: done as the menu does it, and the field gone, as a
    /// command's row (see take).
    func take(_ tip: FirstWeek.Tip) {
        if let command = tip.command { return take(.command(.menu(command))) }
        guard tip == .groups, let page = active else { return }
        editing = false
        typed = ""
        picked = nil
        addTabGroup(containing: page)
    }

    /// Its cross: never said again, and nothing else today.
    func drop(_ tip: FirstWeek.Tip) {
        FirstWeek.shared.used(tip)
        withAnimation(Motion.quick) { typing.tip = nil }
    }
}

/// The line itself: a row's shape in the quiet ink, so it reads as something
/// said under the places and not as one of them. Under the pointer its
/// symbol is a cross, as a tab's icon is in Safari: nothing moves for it.
struct WeekTipRow: View {
    let tip: FirstWeek.Tip
    /// Nil where only the click it names does it.
    let take: (() -> Void)?
    let drop: () -> Void

    @State private var hovering = false

    static let height: CGFloat = 44

    var body: some View {
        if let take {
            row.contentShape(Rectangle()).pressed(to: 0.99, take)
        } else {
            row
        }
    }

    private var row: some View {
        HStack(spacing: 12) {
            ZStack {
                Image(systemName: tip.symbol)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(Palette.muted)
                    .opacity(hovering ? 0 : 1)
                IconButton("xmark", label: "Don't show this again", glyph: 10, size: 20, action: drop)
                    .opacity(hovering ? 1 : 0)
                    .allowsHitTesting(hovering)
            }
            .frame(width: 20, height: 20)
            Text(tip.words)
                .font(.system(size: 14))
                .foregroundStyle(Palette.muted)
                .lineLimit(1)
            Spacer(minLength: 0)
            Text(tip.how)
                .font(.system(size: 13))
                .foregroundStyle(Palette.muted)
                .lineLimit(1)
                .fixedSize()
        }
        .padding(.horizontal, 12)
        .frame(height: Self.height)
        .background {
            if hovering, take != nil {
                RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Palette.chip)
            }
        }
        .hovers($hovering)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(tip.spoken)
        .accessibilityAddTraits(take == nil ? [] : .isButton)
        .accessibilityAction { take?() }
        .accessibilityAction(named: Text("Don't show this again"), drop)
    }
}
