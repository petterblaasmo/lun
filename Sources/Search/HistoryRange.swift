import AppKit

// Clear History by how far back, as Safari offers it: the last hour, today,
// today and yesterday, or all of it (#351). The History menu and Settings ›
// Privacy ask in an alert with the choice under its words, as Safari's does;
// History's own Clear… has it beside its Clear button.
//
// A range takes what Lun's whole clear takes, for that time: the places
// visited, their icons, the tabs Lun put away and where downloads came from.
// What carries no time of its own — the searches learned from sites and
// where links from other apps went — goes only with all of it. Cookies and
// what sites keep are not history here, at any range: the whole clear never
// signed you out either, which is Cookies and sign-ins' own row, worded so
// nobody clears their bank's sign-in by clearing where they have been.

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
    /// The range the alert offers first: the last one chosen, as Safari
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
        let (alert, popup) = made()
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        let range = HistoryRange.allCases[max(0, popup.indexOfSelectedItem)]
        lastChosen = range
        browser.clearHistory(range: range)
    }

    /// The alert, with the popup under its words on the last range chosen;
    /// apart from `ask` so a test can draw it without anyone to answer.
    static func made() -> (alert: NSAlert, popup: NSPopUpButton) {
        let alert = NSAlert()
        let wiping = SettingsPanel.Wiping.history
        alert.messageText = wiping.question
        alert.informativeText = wiping.detail
        alert.addButton(withTitle: wiping.yes)
        alert.addButton(withTitle: "Cancel")
        let popup = NSPopUpButton(frame: NSRect(x: 0, y: 0, width: 200, height: 26), pullsDown: false)
        popup.addItems(withTitles: HistoryRange.allCases.map(\.title))
        popup.selectItem(at: HistoryRange.allCases.firstIndex(of: lastChosen) ?? 0)
        alert.accessoryView = labelled(popup)
        return (alert, popup)
    }

    /// "Clear:" and the popup on one line, as Safari's alert has them.
    private static func labelled(_ popup: NSPopUpButton) -> NSView {
        let label = NSTextField(labelWithString: "Clear:")
        label.font = .systemFont(ofSize: NSFont.systemFontSize)
        let row = NSStackView(views: [label, popup])
        row.orientation = .horizontal
        row.spacing = 8
        row.alignment = .firstBaseline
        row.frame = NSRect(x: 0, y: 0, width: 260, height: 26)
        return row
    }
}
