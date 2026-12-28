import AppKit
import SwiftUI
import WebKit

// The next meeting on a pinned calendar, as Arc's favourites had it: "12m"
// on the pin from a quarter of an hour before, "now" while it is on, and
// Join Meeting in the pin's menu where the page shows a link to the call.
//
// It is read from the page that is pinned (CalendarPage.swift), never from
// the Mac's own calendar: nothing is asked for, and Lun signs in nowhere.
// So it is known only while the pin's page has been awake today, and only
// for the days it has shown. What was read stays when the pin goes to
// sleep, as a meeting read an hour ago is still at the same time. It is
// kept in memory, for today, and written nowhere.
//
// One timer for all of it, on the minute, there only while a calendar is
// pinned. Upstream's own (#2719) reads the Mac's Calendar; its words and its
// choice between two meetings are used here.
@MainActor
final class NextMeeting: ObservableObject {
    static let shared = NextMeeting()

    /// What a calendar's pin says.
    struct Sign: Equatable {
        /// "12m" or "now".
        var word: String
        var meeting: Meeting

        /// "Team sync, 10:00–10:30", in the Mac's own way of writing times.
        var line: String {
            "\(meeting.title), \((meeting.start..<meeting.end).formatted(Date.IntervalFormatStyle(date: .omitted, time: .shortened)))"
        }

        var spoken: String {
            guard let minutes = Int(word.dropLast()) else { return "\(line), now" }
            return "\(line), in \(minutes) \(minutes == 1 ? "minute" : "minutes")"
        }
    }

    /// How long before a meeting it is said.
    nonisolated static let ahead: TimeInterval = 15 * 60
    /// How long a calendar is given to draw its events after it has loaded.
    private static let settles: TimeInterval = 2.5

    /// What one pin says now. Its own, so a minute gone by draws that pin
    /// again and no other.
    final class Says: ObservableObject {
        @Published fileprivate(set) var sign: Sign?
    }
    private var voices: [UUID: Says] = [:]
    /// Every pin's that is no calendar.
    private static let silent = Says()

    /// Show Next Meeting, in a calendar pin's menu: for all of them, on
    /// until it is turned off.
    @Published var on: Bool {
        didSet {
            guard on != oldValue else { return }
            Store.settings.set(on, forKey: Self.key)
            if on { start(); readAll() } else { stop() }
        }
    }
    private static let key = "pins.nextMeeting"

    /// Today's meetings, by the pin they were read from.
    private var known: [UUID: [Meeting]] = [:]
    /// The pins whose page last showed today with nothing in it, once.
    private var blank: Set<UUID> = []
    private var tick: Timer?
    private var clock: NSObjectProtocol?
    private var looks: [UUID: DispatchWorkItem] = [:]

    /// A test run's own time of day.
    private var staged: Date?
    var now: Date { Store.testing ? staged ?? Date() : Date() }

    private init() {
        on = Store.settings.object(forKey: Self.key) as? Bool ?? true
    }

    // MARK: - which pins

    static func calendar(_ tab: Tab) -> Bool {
        tab.pin != nil && !tab.shy && CalendarPage.matches(tab.home ?? tab.address)
    }

    /// One pin is a tab in each window, and in each the same calendar.
    private static func id(_ tab: Tab) -> UUID { tab.pinID ?? tab.id }

    private var pins: [Tab] {
        Browsers.all.flatMap { $0.tabs + $0.parkedTabs }.filter(Self.calendar)
    }

    func says(_ tab: Tab) -> Says {
        guard Self.calendar(tab) else { return Self.silent }
        let id = Self.id(tab)
        if let one = voices[id] { return one }
        let one = Says()
        voices[id] = one
        return one
    }

    // MARK: - the words

    /// The soonest one starting within a quarter of an hour, else the one
    /// that is on and began last: a call about to start is what there is to
    /// do something about, and an afternoon's block mustn't hide it. Of two
    /// at once, the one with a call.
    nonisolated static func sign(of meetings: [Meeting], at now: Date) -> Sign? {
        if let soon = meetings.filter({ $0.start > now && $0.start.timeIntervalSince(now) <= ahead })
            .min(by: { ($0.start, $0.link == nil ? 1 : 0) < ($1.start, $1.link == nil ? 1 : 0) }) {
            // Rounded up: twenty seconds to go is "1m", never "0m".
            return Sign(word: "\(Int((soon.start.timeIntervalSince(now) / 60).rounded(.up)))m", meeting: soon)
        }
        return meetings.filter { $0.start <= now && now < $0.end }
            .max { ($0.start, $0.link == nil ? 0 : 1) < ($1.start, $1.link == nil ? 0 : 1) }
            .map { Sign(word: "now", meeting: $0) }
    }

    /// What is known of today after a page has been read once more. A page
    /// that shows today says all there is of it: a meeting moved is where it
    /// now is, and one taken away is gone. One turned to another week says
    /// nothing. `sure`: that it is empty, which a calendar also is for a
    /// moment before its events have come; `blank` says it was, this time.
    nonisolated static func merged(_ old: [Meeting], with reading: CalendarPage.Reading, now: Date, sure: Bool,
                                   calendar: Calendar = .current) -> (meetings: [Meeting], blank: Bool) {
        let read = CalendarPage.events(in: reading, now: now, calendar: calendar)
        var out = old
        if read.today, !read.meetings.isEmpty || sure {
            out = read.meetings.map { meeting in
                var meeting = meeting
                // Its call was seen when it was opened, and still is its.
                if meeting.link == nil, let id = meeting.id { meeting.link = old.first { $0.id == id }?.link }
                return meeting
            }
        }
        for at in out.indices where out[at].link == nil {
            out[at].link = out[at].id.flatMap { reading.calls[$0] }?.lazy.compactMap(CalendarPage.call).first
        }
        return (kept(out, now: now, calendar: calendar), read.today && read.meetings.isEmpty)
    }

    /// Today's that aren't over, and what comes just past midnight.
    nonisolated static func kept(_ meetings: [Meeting], now: Date, calendar: Calendar = .current) -> [Meeting] {
        let midnight = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: now)) ?? now
        return meetings.filter { $0.end > now && $0.start <= midnight.addingTimeInterval(ahead) }
    }

    // MARK: - on the minute

    private func start() {
        guard on, tick == nil else { return }
        clock = NotificationCenter.default.addObserver(forName: .NSSystemClockDidChange, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.minute() }
        }
        schedule()
    }

    private func stop() {
        tick?.invalidate()
        tick = nil
        if let clock { NotificationCenter.default.removeObserver(clock) }
        clock = nil
        looks.values.forEach { $0.cancel() }
        looks = [:]
        known = [:]
        blank = []
        say()
    }

    /// Once, for the next minute, and again from there: a Mac that slept
    /// or was set to another time is on the minute again after one.
    private func schedule() {
        tick?.invalidate()
        // Just past it, so a meeting that starts on it is "now".
        let next = (Date().timeIntervalSinceReferenceDate / 60).rounded(.down) * 60 + 60.5
        let timer = Timer(fire: Date(timeIntervalSinceReferenceDate: next), interval: 0, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { self?.minute() }
        }
        timer.tolerance = 0.5
        RunLoop.main.add(timer, forMode: .common)
        tick = timer
    }

    private func minute() {
        let pins = pins
        guard on, !pins.isEmpty else { return stop() }
        let ids = Set(pins.map(Self.id))
        known = known.filter { ids.contains($0.key) }
        voices = voices.filter { ids.contains($0.key) }
        say()
        pins.forEach { read($0) }
        schedule()
    }

    private func say() {
        let now = now
        known = known.mapValues { Self.kept($0, now: now) }
        for id in known.keys where voices[id] == nil { voices[id] = Says() }
        for (id, one) in voices {
            let sign = known[id].flatMap { Self.sign(of: $0, at: now) }
            if one.sign != sign { one.sign = sign }
        }
    }

    // MARK: - reading

    /// A calendar's pin has come on screen, or its page has come in.
    func look(at tab: Tab) {
        guard on, Self.calendar(tab) else { return }
        start()
        let id = Self.id(tab)
        looks[id]?.cancel()
        let look = DispatchWorkItem { [weak self, weak tab] in
            self?.looks[id] = nil
            if let tab { self?.read(tab) }
        }
        looks[id] = look
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.settles, execute: look)
    }

    private func readAll() { pins.forEach { read($0) } }

    /// Only a page that is there already, and is still the calendar: a pin
    /// asleep isn't woken for it.
    private func read(_ tab: Tab, _ done: (() -> Void)? = nil) {
        guard !tab.asleep, !tab.loading, let web = tab.built, CalendarPage.matches(web.url) else { done?(); return }
        let id = Self.id(tab), now = now
        web.evaluateJavaScript(CalendarPage.script, in: nil, in: Web.world) { [weak self] result in
            guard let self, let text = try? result.get() as? String,
                  let reading = try? JSONDecoder().decode(CalendarPage.Reading.self, from: Data(text.utf8)) else { done?(); return }
            let old = self.known[id] ?? [], sure = self.blank.contains(id)
            Task {
                let new = await Task.detached { Self.merged(old, with: reading, now: now, sure: sure) }.value
                if self.on {
                    self.known[id] = new.meetings
                    if new.blank { self.blank.insert(id) } else { self.blank.remove(id) }
                    self.say()
                }
                done?()
            }
        }
    }

    // MARK: - joining

    /// The call, opened as a click on its link in the pin's page is: in a
    /// peek or a tab of its own, by Links from pinned tabs, and in the space
    /// its site is sent to. Never in the pin, which is the calendar's.
    func join(_ link: URL, from tab: Tab, in browser: Browser) {
        let page = tab.built?.url ?? tab.home
        // A peek is a page over the one it came from.
        if tab === browser.active, !browser.prefs.pinLinksOpenTabs, browser.peeksFromPin(link, in: tab, on: page) {
            return browser.peek(link, from: tab)
        }
        guard !browser.sendToSpace(link, from: tab) else { return }
        _ = browser.open(link, foreground: true, from: tab, mayWait: true, link: true)
    }

    // MARK: - test runs

    /// The bench's "meetings": which host is a calendar and what time it is
    /// ("host", "now"), a pin's page read at once ("read"), the switch
    /// ("show"), the call joined ("join"); answers what is known and said.
    func bench(_ request: [String: Any], tab: Tab?, in browser: Browser, answer: @escaping ([String: Any]) -> Void) {
        guard Store.testing else { return answer(["error": "meetings only works on a --test run"]) }
        if let host = request["host"] as? String { CalendarPage.stagedHost = host }
        if let time = request["now"] as? String { staged = CalendarPage.moment(time, calendar: .current) }
        if let on = request["show"] as? Bool { self.on = on }
        if request["minute"] as? Bool == true { minute() } else { say() }
        if request["join"] as? Bool == true, let tab, let link = says(tab).sign?.meeting.link { join(link, from: tab, in: browser) }
        let said = {
            answer(["on": self.on, "ticking": self.tick != nil,
                    "known": self.known.values.flatMap { $0 }.map { [$0.title, $0.start.ISO8601Format(), $0.end.ISO8601Format(), $0.link?.absoluteString ?? ""] },
                    "signs": self.pins.compactMap { pin in
                        self.says(pin).sign.map { ["id": Bench.short(pin), "word": $0.word, "line": $0.line, "spoken": $0.spoken,
                                                   "link": $0.meeting.link?.absoluteString ?? ""] }
                    }])
        }
        if request["read"] as? Bool == true, let tab { read(tab, said) } else { said() }
    }
}

// MARK: - on the pin

extension View {
    /// What hangs from a pin's icon: the next meeting on a calendar's, which
    /// the count of what is unread there gives way to; on any other pin that
    /// count. `shown`: not while the icon is something else, nor
    /// while ⌘ is held and it is the tab's number (`numbers`).
    func pinBadge(_ count: String?, of tab: Tab, shown: Bool, icon: CGFloat, ring: Color?, under numbers: TabNumbers) -> some View {
        modifier(PinBadge(count: shown ? count : nil, tab: tab, shown: shown, icon: icon, ring: ring, numbers: numbers))
    }

    /// A pin's tooltip: its name, and under it the next meeting on a
    /// calendar's.
    func pinHelp(_ text: String, of tab: Tab) -> some View { modifier(PinHelp(text: text, tab: tab)) }
}

struct PinBadge: ViewModifier {
    @Environment(\.spaceTint) private var tint
    @ObservedObject private var says: NextMeeting.Says
    @ObservedObject private var numbers: TabNumbers
    private let count: String?
    private let tab: Tab
    private let calendar: Bool
    private let shown: Bool
    private let icon: CGFloat
    private let ring: Color?

    init(count: String?, tab: Tab, shown: Bool, icon: CGFloat, ring: Color?, numbers: TabNumbers) {
        says = NextMeeting.shared.says(tab)
        self.count = count
        self.tab = tab
        calendar = NextMeeting.calendar(tab)
        self.shown = shown
        self.icon = icon
        self.ring = ring
        self.numbers = numbers
    }

    func body(content: Content) -> some View {
        let numbered = numbers.shown[tab.id] != nil
        let sign = shown && !numbered ? says.sign : nil
        cut(content, for: sign)
            .unreadBadge(sign == nil && !numbered ? count : nil, icon: icon, ring: ring)
            .overlay(alignment: .topTrailing) {
                if let sign { hung(sign, ring: .clear) }
            }
            // Its coming and going, not each minute's new number.
            .animation(Motion.quick, value: sign == nil)
            .modifier(Looks(tab: tab, nav: tab.nav))
    }

    /// By its end, not its middle: a word is wider than a count, and from the
    /// middle it left the square. Its end is where a one-digit count's is.
    private func hung(_ sign: NextMeeting.Sign, ring: Color) -> some View {
        Color.clear
            .frame(width: 0, height: 0)
            .overlay(alignment: .trailing) {
                UnreadBadge(count: sign.word, icon: icon, ring: ring, fill: tint ?? Palette.ink,
                            ink: tint.map(PinBadge.ink) ?? Palette.ground, says: sign.spoken)
            }
            .offset(x: icon * 0.5, y: -icon * 0.12)
            .transition(.pop)
    }

    /// The icon with room taken out of it for the word and a ring around it.
    /// The count's ring is the square's grey laid over the icon, which lets it
    /// through: a blue word on a calendar's blue icon ran into it.
    @ViewBuilder
    private func cut(_ icon: Content, for sign: NextMeeting.Sign?) -> some View {
        if calendar {
            icon.mask {
                Rectangle()
                    .padding(-self.icon)
                    .overlay(alignment: .topTrailing) {
                        if let sign { hung(sign, ring: .black).blendMode(.destinationOut) }
                    }
                    .compositingGroup()
            }
        } else {
            icon
        }
    }

    /// White, as on the count, unless the space's colour is too light for it.
    nonisolated static func ink(on colour: Color) -> Color {
        guard let own = NSColor(colour).usingColorSpace(.sRGB) else { return .white }
        let ground = PageColour(red: own.redComponent, green: own.greenComponent, blue: own.blueComponent)
        return ground.contrast(PageColour(red: 1, green: 1, blue: 1)) >= 3.5 ? .white : .black
    }
}

/// Has a calendar's page read once it is there, and once it has come in.
private struct Looks: ViewModifier {
    let tab: Tab
    @ObservedObject var nav: Navigation

    func body(content: Content) -> some View {
        content
            .onAppear { NextMeeting.shared.look(at: tab) }
            .onChange(of: nav.loading) { _, loading in
                if !loading { NextMeeting.shared.look(at: tab) }
            }
    }
}

private struct PinHelp: ViewModifier {
    @ObservedObject private var says: NextMeeting.Says
    private let text: String

    init(text: String, tab: Tab) {
        says = NextMeeting.shared.says(tab)
        self.text = text
    }

    func body(content: Content) -> some View {
        content.help(text.isEmpty ? "" : [text, says.sign?.line].compactMap { $0 }.joined(separator: "\n"))
    }
}

/// What VoiceOver says of a tab, with the next meeting after it on a
/// calendar's pin: the word drawn there is inside the tab, which is one thing
/// to hear (SpokenTab).
struct MeetingSpoken: ViewModifier {
    @ObservedObject private var says: NextMeeting.Says
    private let words: String

    init(_ tab: Tab, after words: String) {
        says = NextMeeting.shared.says(tab)
        self.words = words
    }

    func body(content: Content) -> some View {
        content.accessibilityValue([words, says.sign?.spoken ?? ""].filter { !$0.isEmpty }.joined(separator: ", "))
    }
}

/// The meeting on a pinned row: a quiet word at its end, where the row has its
/// name already and room to say it.
struct MeetingWord: View {
    @Environment(\.greys) private var greys
    @ObservedObject private var says: NextMeeting.Says
    private let tab: Tab
    /// Whether it is the last thing in the row.
    private let last: Bool

    init(tab: Tab, last: Bool) {
        says = NextMeeting.shared.says(tab)
        self.tab = tab
        self.last = last
    }

    var body: some View {
        let sign = says.sign
        // There with nothing to say too, so the page is read for it, and
        // then without the row's own space before it.
        ZStack {
            if let sign {
                Text(sign.word)
                    .font(.system(size: 12, weight: .medium).monospacedDigit())
                    .foregroundStyle(greys.soft)
                    .fixedSize()
                    .padding(.trailing, last ? 12 : 0)
                    .help(sign.line)
                    .accessibilityLabel(sign.spoken)
                    .transition(.opacity)
            }
        }
        .padding(.leading, sign == nil ? -8 : 0)
        .animation(Motion.quick, value: sign == nil)
        .modifier(Looks(tab: tab, nav: tab.nav))
    }
}

// MARK: - in the pin's menu

/// The first line of a calendar pin's menu while a meeting with a call is
/// near or on: what the menu was opened for then.
struct JoinMeeting: View {
    @ObservedObject private var says: NextMeeting.Says
    private let browser: Browser
    private let tab: Tab

    init(browser: Browser, tab: Tab) {
        says = NextMeeting.shared.says(tab)
        self.browser = browser
        self.tab = tab
    }

    var body: some View {
        if let link = says.sign?.meeting.link {
            Button("Join Meeting") { NextMeeting.shared.join(link, from: tab, in: browser) }
            Divider()
        }
    }
}

struct ShowNextMeeting: View {
    let tab: Tab
    @ObservedObject private var meetings = NextMeeting.shared

    init(tab: Tab) { self.tab = tab }

    var body: some View {
        if NextMeeting.calendar(tab) { Toggle("Show Next Meeting", isOn: $meetings.on) }
    }
}
