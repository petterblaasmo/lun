import AppKit
import SwiftUI

// Clear History by how far back, as Safari offers it: the last hour, today,
// today and yesterday, or all of it (#351). The History menu and Settings ›
// Privacy ask in a question with the choice under its words, as Safari's does;
// History's own Clear… has it beside its Clear button.
//
// A range takes what Lun's whole clear takes, for that time: the places
// visited, their icons, the tabs in the Archive and where downloads came from.
// What carries no time of its own — the searches learned from sites, where
// links from other apps went and the sites put in the side panel — goes only
// with all of it. Cookies and what sites keep are not history here, at any
// range: the whole clear never signed you out either, which is Cookies and
// sign-ins' own row, worded so nobody clears their bank's sign-in by
// clearing where they have been.

enum HistoryRange: String, CaseIterable, Identifiable {
    case lastHour, today, todayAndYesterday, all

    var id: Self { self }

    /// Safari's words, lower case as they follow "Clear".
    var title: String {
        switch self {
        case .lastHour: return "the last hour"
        case .today: return "today"
        case .todayAndYesterday: return "today and yesterday"
        case .all: return "all history"
        }
    }

    /// Standing alone, as History's own popup shows it.
    var label: String { title.prefix(1).uppercased() + title.dropFirst() }

    /// Where the range starts: an hour before `now`, the start of today or
    /// of yesterday as `calendar` has the day, or the beginning of time.
    func since(now: Date = Date(), calendar: Calendar = .current) -> Date {
        switch self {
        case .lastHour:
            return now.addingTimeInterval(-3_600)
        case .today:
            return calendar.startOfDay(for: now)
        case .todayAndYesterday:
            let today = calendar.startOfDay(for: now)
            // By the calendar, not 24 hours: a day the clocks change is 23 or 25.
            return calendar.date(byAdding: .day, value: -1, to: today) ?? today.addingTimeInterval(-86_400)
        case .all:
            return .distantPast
        }
    }
}

@MainActor
enum HistoryClearing {
    /// The range the question offers first: the last one chosen, as Safari
    /// keeps it, else the least of them, so a Return pressed without reading
    /// takes an hour and not everything.
    static var lastChosen: HistoryRange {
        get { UserDefaults.standard.string(forKey: key).flatMap(HistoryRange.init) ?? .lastHour }
        set { UserDefaults.standard.set(newValue.rawValue, forKey: key) }
    }
    private static let key = "historyClearRange"

    /// Asks how far back, then clears that much of `browser`'s profile's
    /// history. In a test run, which has nobody to answer, it takes `.all`
    /// at once, as Settings' other asks do.
    static func ask(in browser: Browser) {
        guard !Store.testing else { return browser.clearHistory(range: .all) }
        let question = made()
        guard question.run() else { return }
        let range = HistoryRange.allCases[max(0, question.choice?.picked ?? 0)]
        lastChosen = range
        browser.clearHistory(range: range)
    }

    /// The question, with "Clear:" and the ranges under its words on the
    /// last range chosen, as Safari's alert has them; apart from `ask` so a
    /// test can draw it without anyone to answer.
    static func made() -> Question {
        let wiping = SettingsPanel.Wiping.history
        return Question(wiping.question, detail: wiping.detail, confirm: wiping.yes, destructive: true,
                        choice: .init(label: "Clear:", options: HistoryRange.allCases.map(\.title),
                                      picked: HistoryRange.allCases.firstIndex(of: lastChosen) ?? 0))
    }
}

/// Keep history or keep none (#1244), beside Clear… in Settings › Privacy
/// and on History's own: the clear that never has to be made. Cookies and
/// sign-ins stay either way, which is what a private tab can't give.
struct HistoryKeeping: View {
    @ObservedObject var prefs: Preferences

    var body: some View {
        PopUp("Keep history", shows: HistoryKeeping.title(prefs.keepsHistory), selection: $prefs.keepsHistory) {
            Text(HistoryKeeping.title(true)).tag(true)
            Text(HistoryKeeping.title(false)).tag(false)
        }
    }

    static func title(_ keeps: Bool) -> String { keeps ? "Keep history" : "Keep no history" }
}
