import Foundation

// What a calendar's page says of its events, read as a screen reader reads
// it: the names the page gives them ("9am to 10am, Team sync, …, December
// 28, 2026"), and where it says so in machine form, the day, the times and
// the call. For the next meeting on a calendar's pin (NextMeeting.swift).
//
// The sites say it each in their own way, in the language the page is in,
// and may change it any day. So the reading is a strict one: a name is an
// event only when one stretch of it is a time, a word for "to" and another
// time, with nothing left over, on a day that is written out and that
// nothing else contradicts. Anything else is no event. A meeting that isn't
// shown is a pin as it was; a wrong one is a call missed.

/// An event as the pin needs it.
struct Meeting: Equatable {
    /// The page's own name for it, where it has one: the same event read
    /// again, or opened, is known by it.
    var id: String?
    var title: String
    var start: Date
    var end: Date
    /// The call, if the page shows a link to one.
    var link: URL?
}

enum CalendarPage {
    /// The sites whose page is a calendar, and where on them it is.
    static let sites: [(host: String, path: String)] = [
        ("calendar.google.com", ""),
        ("outlook.live.com", "/calendar"), ("outlook.office.com", "/calendar"), ("outlook.office365.com", "/calendar"),
        ("outlook.cloud.microsoft", "/calendar"),
        ("calendar.notion.so", ""), ("calendar.notion.com", ""),
        ("calendar.proton.me", ""),
        ("www.icloud.com", "/calendar"),
        ("app.fastmail.com", "/calendar"),
    ]
    /// A test run's own host and port, its made-up calendar.
    nonisolated(unsafe) static var stagedHost: String?

    /// Whether an address is a calendar's: the whole host, never one that
    /// only begins or ends with it, and Outlook's calendar but not its mail.
    static func matches(_ url: URL?) -> Bool {
        guard let url, let host = url.host()?.lowercased() else { return false }
        if Store.testing, let stagedHost, "\(host):\(url.port ?? 0)" == stagedHost { return true }
        guard url.scheme?.lowercased() == "https" else { return false }
        return sites.contains { site in
            host == site.host && (site.path.isEmpty || url.path == site.path || url.path.hasPrefix(site.path + "/"))
        }
    }

    // MARK: - what the page is asked

    /// One thing on the page that has a time in its name.
    struct Said: Decodable, Equatable {
        var id: String?
        var label: String
        /// The words drawn in it, each by itself.
        var pieces: [String] = []
        /// The day of the column it stands in, as the page keeps it.
        var day: String?
        /// The start and the end in machine form, where the page has them.
        var from: String?
        var to: String?
        /// Its title is struck through: how Google draws one declined.
        var struck = false
        var links: [String] = []
    }

    struct Reading: Decodable, Equatable {
        /// The language the page says it is in.
        var lang = ""
        var said: [Said] = []
        /// The days it has columns for, as Google keeps them.
        var days: [String] = []
        /// Links to calls that stand in an opened event, by the event's id.
        var calls: [String: [String]] = [:]
    }

    /// Run in Lun's own world, where the page can't see it. It only looks:
    /// at names, times and links that are there already, in the page and in
    /// the frames of its own site (iCloud draws its calendar in one).
    static let script = #"""
    (() => {
      const clock = /\d\s*[:.h]\s*\d\d|\d\s*[ap]\.?\s?m\b|\d\s*uhr\b|\d\s?h\b/i;
      const call = /meet\.google\.com|zoom\.us|teams\.(microsoft|live)\.com|webex\.com/i;
      const out = { lang: document.documentElement.lang || '', said: [], days: [], calls: {} };
      const cut = (text, most) => (text || '').trim().slice(0, most);
      const hrefs = (one) => [...one.querySelectorAll('a[href]')].map(a => a.href).filter(h => call.test(h)).slice(0, 4);
      const pages = [document];
      for (const frame of document.querySelectorAll('iframe')) {
        try { if (frame.contentDocument) pages.push(frame.contentDocument); } catch (e) {}
      }
      let left = 400;
      for (const page of pages) {
        if (!out.lang) out.lang = page.documentElement.lang || '';
        for (const one of page.querySelectorAll('[data-datekey]')) {
          if (!out.days.includes(one.dataset.datekey) && out.days.length < 60) out.days.push(one.dataset.datekey);
        }
        for (const one of page.querySelectorAll('[data-eventid],[aria-label],[title]')) {
          if (left <= 0) break;
          const id = one.dataset.eventid || null;
          let label = one.getAttribute('aria-label') || '';
          if (!clock.test(label)) {
            const by = (one.getAttribute('aria-labelledby') || '').split(/\s+/).filter(Boolean)
              .map(n => page.getElementById(n)?.textContent || '').join(' ');
            label = clock.test(by) ? by : (one.getAttribute('title') || '');
          }
          if (!id && !clock.test(label)) continue;
          const pieces = [];
          let struck = false;
          const walk = page.createTreeWalker(one, NodeFilter.SHOW_TEXT);
          while (pieces.length < 14 && walk.nextNode()) {
            const text = cut(walk.currentNode.nodeValue, 500);
            if (!text) continue;
            pieces.push(text);
            for (let up = walk.currentNode.parentElement; up && one.contains(up); up = up.parentElement) {
              if (page.defaultView.getComputedStyle(up).textDecorationLine.includes('line-through')) { struck = true; break; }
            }
          }
          if (!clock.test(label)) label = pieces.filter(p => clock.test(p)).sort((a, b) => b.length - a.length)[0] || '';
          const links = hrefs(one);
          const inside = one.closest('[role=dialog]');
          if (id && inside && links.length) (out.calls[id] = out.calls[id] || []).push(...links);
          if (!label) continue;
          left--;
          const times = [...one.querySelectorAll('time[datetime]')].map(t => t.getAttribute('datetime'));
          out.said.push({
            id, label: cut(label, 900), pieces, struck, links,
            day: one.closest('[data-datekey]')?.dataset.datekey || one.closest('[data-date]')?.dataset.date || null,
            from: one.dataset.start || times[0] || null, to: one.dataset.end || times[1] || null,
          });
        }
        // An opened event: its call is in the card, which knows it by id on
        // the card or on one of its buttons.
        for (const card of page.querySelectorAll('[role=dialog]')) {
          const id = card.dataset.eventid || card.querySelector('[data-eventid]')?.dataset.eventid
            || card.closest('[data-eventid]')?.dataset.eventid;
          const links = hrefs(card);
          if (id && links.length) out.calls[id] = [...(out.calls[id] || []), ...links];
        }
      }
      return JSON.stringify(out);
    })()
    """#

    // MARK: - what it comes to

    /// The events a reading holds, each once, and whether it shows `now`'s
    /// day at all: a page turned to another week says nothing of today.
    static func events(in reading: Reading, now: Date, calendar: Calendar = .current) -> (meetings: [Meeting], today: Bool) {
        let words = Words.of(reading.lang)
        var out: [Meeting] = []
        for said in reading.said {
            guard var meeting = event(said, words: words, now: now, calendar: calendar) else { continue }
            if meeting.link == nil, let id = meeting.id { meeting.link = reading.calls[id]?.lazy.compactMap(call).first }
            // Drawn twice (all of it and its title, or in both days of a
            // night): one event, with the link if either has it.
            if let at = out.firstIndex(where: { $0.start == meeting.start && $0.end == meeting.end && $0.title == meeting.title }) {
                out[at].link = out[at].link ?? meeting.link
                out[at].id = out[at].id ?? meeting.id
            } else {
                out.append(meeting)
            }
        }
        let today = calendar.startOfDay(for: now)
        let days = out.map { calendar.startOfDay(for: $0.start) }
        let shown = reading.days.contains { day($0, calendar: calendar) == today } || days.contains(today)
            // With events on both sides of it, the day is there and empty.
            || (days.contains { $0 < today } && days.contains { $0 > today })
        return (out, shown)
    }

    /// One name as an event, nil when it isn't one for certain.
    static func event(_ said: Said, words: Words, now: Date, calendar: Calendar = .current) -> Meeting? {
        guard !said.struck else { return nil }
        let (text, dates) = words.marked(plain(said.label))
        let parts = Part.split(text)
        // All day, declined, cancelled: said in a part of its own.
        guard !parts.contains(where: { words.leavesOut($0.text) }) else { return nil }
        let spans = parts.compactMap { part in words.span(part.text).map { (part: part, span: $0) } }
        guard let (part, span) = spans.first, spans.count == 1 || (said.id != nil && part.range.lowerBound == parts.first?.range.lowerBound)
        else { return nil }

        // The title stands before the times, or after them (Outlook, Google).
        // The day may stand between the two, and is no part of a title.
        let after = String(text[part.range.upperBound...])
        let ahead = parts.prefix { $0.range.lowerBound < part.range.lowerBound }
        let named = ahead.lastIndex { !words.bare($0.text) }
        let title: String
        var beside = after
        if let named {
            title = words.expanded(trimmed(String(text[..<ahead[named].range.upperBound])), dates)
            beside += ahead[ahead.index(after: named)...].map { "," + $0.text }.joined()
        } else {
            title = first(of: after, said.pieces, words, dates)
            beside += ahead.map { "," + $0.text }.joined()
        }
        guard !title.isEmpty, !words.cancelled(title) else { return nil }

        guard let (start, end) = times(said, span: span, dates: dates, beside: beside,
                                       now: now, calendar: calendar), start < end,
              end.timeIntervalSince(start) < 24 * 3600 else { return nil }
        let links = said.links + title.components(separatedBy: .whitespaces) + said.label.components(separatedBy: CharacterSet(charactersIn: " ,\n"))
        return Meeting(id: said.id, title: title, start: start, end: end, link: links.lazy.compactMap(call).first)
    }

    private static func times(_ said: Said, span: Words.Span, dates: [Words.Day], beside: String,
                              now: Date, calendar: Calendar) -> (Date, Date)? {
        // In machine form, and saying what the words say: a page may keep
        // them for the whole series, or in another time zone.
        if let from = said.from.flatMap({ moment($0, calendar: calendar) }), let to = said.to.flatMap({ moment($0, calendar: calendar) }) {
            let parts = calendar.dateComponents([.hour, .minute], from: from)
            return parts.hour == span.from.hour && parts.minute == span.from.minute ? (from, to) : nil
        }
        func on(_ day: Date, _ time: Words.Time) -> Date? {
            // Through the calendar, so nine is nine on the day the clocks
            // change too.
            var parts = calendar.dateComponents([.year, .month, .day], from: day)
            parts.hour = time.hour
            parts.minute = time.minute
            return calendar.date(from: parts)
        }
        func tomorrow(_ day: Date) -> Date? { calendar.date(byAdding: .day, value: 1, to: day) }
        let over = (span.to.hour, span.to.minute) < (span.from.hour, span.from.minute)

        // The days in the times themselves: 11pm on one to 1am on the next.
        if let first = span.fromDay ?? span.toDay {
            guard let start = dates[first].date(near: now, calendar: calendar) else { return nil }
            let last: Date?
            if let from = span.fromDay, let to = span.toDay, from != to {
                last = dates[to].date(near: now, calendar: calendar)
            } else {
                last = over ? tomorrow(start) : start
            }
            guard let last, let a = on(start, span.from), let b = on(last, span.to) else { return nil }
            return (a, b)
        }
        // Else the day in the rest of the name, and the column's.
        let named = beside.unicodeScalars.compactMap { Words.index(of: $0) }.map { dates[$0] }
        let full = Set(named.filter { $0.year != nil }.compactMap { $0.date(near: now, calendar: calendar) })
        let column = said.day.flatMap { Self.day($0, calendar: calendar) }
        let day: Date
        if let column {
            if full.isEmpty {
                // Past midnight it may be either day's column.
                guard !over else { return nil }
                day = column
            } else if full.contains(column) {
                day = column
            } else {
                guard over, full.count == 1, let one = full.first, tomorrow(one) == column else { return nil }
                day = one
            }
        } else if let one = full.first, full.count == 1 {
            day = one
        } else {
            let loose = Set(named.compactMap { $0.date(near: now, calendar: calendar) })
            guard full.isEmpty, loose.count == 1, let one = loose.first else { return nil }
            day = one
        }
        guard let start = on(day, span.from), let until = over ? tomorrow(day) : day, let end = on(until, span.to) else { return nil }
        return (start, end)
    }

    // MARK: - pieces

    /// A stretch of a name between its commas.
    struct Part {
        var text: String
        var range: Range<String.Index>

        static func split(_ text: String) -> [Part] {
            text.split(whereSeparator: { ",\n⋅·•|".contains($0) }).map { Part(text: trimmed(String($0)), range: $0.startIndex..<$0.endIndex) }
        }
    }

    /// The first thing said after the times. A title may have commas of its
    /// own: the page draws it by itself too, which says where it ends.
    private static func first(of after: String, _ pieces: [String], _ words: Words, _ dates: [Words.Day]) -> String {
        let rest = words.expanded(trimmed(after), dates)
        let whole = pieces.map { trimmed(plain($0)) }.filter { piece in
            guard !piece.isEmpty, rest.hasPrefix(piece) else { return false }
            return rest.dropFirst(piece.count).first.map { ",\n⋅·".contains($0) } ?? true
        }.max { $0.count < $1.count }
        return whole ?? words.expanded(Part.split(trimmed(after)).first?.text ?? "", dates)
    }

    private static func trimmed(_ text: String) -> String {
        text.trimmingCharacters(in: CharacterSet(charactersIn: " ,\n⋅·•|:").union(.whitespacesAndNewlines))
    }

    /// Every kind of space as one, and the marks that only turn the writing
    /// left out: macOS and the sites put a narrow space before "pm".
    static func plain(_ text: String) -> String {
        var out = ""
        for one in text.unicodeScalars {
            switch one {
            case "\u{200E}", "\u{200F}", "\u{202A}"..."\u{202E}", "\u{2066}"..."\u{2069}", "\u{200B}", "\u{00AD}": continue
            // Lun's own marks for days, below: never a page's.
            case "\u{E000}"..."\u{F8FF}": continue
            case "\n", "\r": out.append("\n")
            default: out.unicodeScalars.append(one.properties.isWhitespace ? " " : one)
            }
        }
        return out.replacingOccurrences(of: " {2,}", with: " ", options: .regularExpression)
    }

    /// A day as a page keeps it on a column: "2026-12-28", "20261228", or
    /// Google's own number, which is the year since 1970, the month and the
    /// day in one.
    static func day(_ text: String, calendar: Calendar) -> Date? {
        let digits = text.prefix(10).filter { $0 != "-" }
        guard let number = Int(digits), text.allSatisfy({ $0.isASCII && ($0.isNumber || "-T:Z+.".contains($0)) }) else { return nil }
        let (y, m, d) = digits.count == 8 ? (number / 10_000, number / 100 % 100, number % 100)
            : text.count <= 6 ? (1970 + number >> 9, number >> 5 & 15, number & 31) : (0, 0, 0)
        return Words.Day(year: y, month: m, day: d).date(near: .distantPast, calendar: calendar)
    }

    /// A time in machine form, with its zone or in this Mac's.
    static func moment(_ text: String, calendar: Calendar) -> Date? {
        let iso = ISO8601DateFormatter()
        for options in [ISO8601DateFormatter.Options.withInternetDateTime, [.withInternetDateTime, .withFractionalSeconds]] {
            iso.formatOptions = options
            if let date = iso.date(from: text) { return date }
        }
        let format = DateFormatter()
        format.locale = Locale(identifier: "en_US_POSIX")
        format.timeZone = calendar.timeZone
        for pattern in ["yyyy-MM-dd'T'HH:mm:ss", "yyyy-MM-dd'T'HH:mm", "yyyy-MM-dd HH:mm"] {
            format.dateFormat = pattern
            if let date = format.date(from: text) { return date }
        }
        return nil
    }

    /// A link to a call, nil for any other: Meet, Zoom, Teams and Webex, by
    /// whole hosts. Google sends links by way of itself.
    static func call(_ text: String) -> URL? {
        guard let url = URL(string: text.trimmingCharacters(in: CharacterSet(charactersIn: "<>()\"'.;"))),
              url.scheme?.lowercased() == "https", url.user() == nil, let host = url.host()?.lowercased() else { return nil }
        if host == "www.google.com", url.path == "/url",
           let on = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first(where: { $0.name == "q" || $0.name == "url" })?.value {
            return URL(string: on)?.host()?.lowercased() == host ? nil : call(on)
        }
        let path = url.path.lowercased()
        func under(_ site: String) -> Bool { host == site || host.hasSuffix("." + site) }
        switch true {
        case host == "meet.google.com":
            return path.range(of: #"^/([a-z]{3}-[a-z]{4}-[a-z]{3}|lookup/.+)$"#, options: .regularExpression) != nil ? url : nil
        case under("zoom.us"):
            return path.range(of: #"^/(j|w|my|s|wc)/.+"#, options: .regularExpression) != nil ? url : nil
        case host == "teams.microsoft.com", host == "teams.live.com":
            return path.hasPrefix("/l/meetup-join/") || path.hasPrefix("/meet/") ? url : nil
        case under("webex.com"):
            return path.contains("/meet/") || path.contains("j.php") || path.contains("/wbxmjs/joinservice/") ? url : nil
        default:
            return nil
        }
    }
}

// MARK: - the languages

extension CalendarPage {
    /// The words a name is read with: the months and weekdays of the
    /// languages Lun reads, the page's own first, and the few words that
    /// stand between and beside two times.
    struct Words {
        struct Time: Equatable { var hour: Int; var minute: Int }

        /// A time, "to", and another; and the days that stand with them, by
        /// their place among the name's.
        struct Span: Equatable {
            var from: Time
            var to: Time
            var fromDay: Int?
            var toDay: Int?
        }

        struct Day: Equatable {
            var year: Int?
            var month: Int
            var day: Int
            /// As it was written.
            var text = ""

            /// The day itself; without a year, the one nearest to `now`.
            func date(near now: Date, calendar: Calendar) -> Date? {
                func real(_ year: Int) -> Date? {
                    guard (1970...2200).contains(year) else { return nil }
                    // Not the 31st of a month with thirty, which is the next one's first.
                    guard let date = calendar.date(from: DateComponents(year: year, month: month, day: day)),
                          calendar.component(.day, from: date) == day, calendar.component(.month, from: date) == month else { return nil }
                    return calendar.startOfDay(for: date)
                }
                if let year { return real(year) }
                let this = calendar.component(.year, from: now)
                return [this - 1, this, this + 1].compactMap(real).min { abs($0.timeIntervalSince(now)) < abs($1.timeIntervalSince(now)) }
            }
        }

        private let months: [String: Int]
        private let date: NSRegularExpression
        private let weekday: NSRegularExpression

        /// The languages read whatever the page says it is in: a page's
        /// own may be missing, or be another than its dates'.
        static let languages = ["en", "nb", "nn", "da", "sv", "fi", "de", "nl", "fr", "es", "pt", "it"]
        nonisolated(unsafe) private static var kept: [String: Words] = [:]
        private static let lock = NSLock()

        static func of(_ lang: String) -> Words {
            let lang = lang.split(whereSeparator: { "-_".contains($0) }).first.map { $0.lowercased() } ?? ""
            lock.lock()
            defer { lock.unlock() }
            if let known = kept[lang] { return known }
            let words = Words(lang)
            kept[lang] = words
            return words
        }

        private init(_ lang: String) {
            // None of two letters: Norwegian's Thursday is "to", which stands
            // between two times in English.
            func names(_ language: String) -> (months: [String: Set<Int>], days: Set<String>) {
                let format = DateFormatter()
                format.locale = Locale(identifier: language)
                format.calendar = Calendar(identifier: .gregorian)
                var months: [String: Set<Int>] = [:]
                for list in [format.monthSymbols, format.shortMonthSymbols, format.standaloneMonthSymbols, format.shortStandaloneMonthSymbols] {
                    for (at, name) in (list ?? []).enumerated() { months[Words.key(name), default: []].insert(at + 1) }
                }
                let days = [format.weekdaySymbols, format.shortWeekdaySymbols, format.standaloneWeekdaySymbols, format.shortStandaloneWeekdaySymbols]
                    .flatMap { $0 ?? [] }.map(Words.key)
                return (months.filter { $0.key.count > 2 && !$0.key.contains(where: \.isNumber) }, Set(days.filter { $0.count > 2 }))
            }
            let own: (months: [String: Set<Int>], days: Set<String>) = Locale.LanguageCode(lang).isISOLanguage ? names(lang) : ([:], [])
            var months = own.months.compactMapValues { $0.count == 1 ? $0.first : nil }
            var days = own.days
            var others: [String: Set<Int>] = [:]
            for language in Words.languages where language != lang {
                let more = names(language)
                others.merge(more.months) { $0.union($1) }
                days.formUnion(more.days)
            }
            // One that is two months in two languages is neither.
            for (name, which) in others where months[name] == nil && which.count == 1 { months[name] = which.first }
            self.months = months

            func any(_ names: some Collection<String>) -> String {
                names.sorted { ($0.count, $0) > ($1.count, $1) }.map(NSRegularExpression.escapedPattern).joined(separator: "|")
            }
            let month = "(?:\(any(months.keys)))", week = "(?:\(any(days)))"
            // A weekday before it goes with it: "Monday, December 28, 2026".
            let lead = #"(?:(?<!\p{L})"# + week + #"\.?,? (?:den |the |le |el )?)?"#
            let forms = [
                // 28. desember 2026, 28 de diciembre de 2026, 1er janvier
                lead + #"(?<![\d:.,/])(\d{1,2})(?:er|º|ª)?\.?º? (?:de |di |do )?("# + month + #")(?!\p{L})\.?(?:,? (?:de |del )?(\d{4})(?!\d))?"#,
                // December 28, 2026
                lead + #"(?<!\p{L})("# + month + #")\.? (\d{1,2})(?:st|nd|rd|th)?(?!\d|[:.h]\d|\p{L})(?:,? (\d{4})(?!\d))?"#,
                // 2026-12-28
                #"(?<!\d)(\d{4})-(\d{2})-(\d{2})(?!\d)"#,
                // 28.12.2026
                lead + #"(?<!\d)(\d{1,2})\. ?(\d{1,2})\. ?(\d{4})(?!\d)"#,
            ]
            date = try! NSRegularExpression(pattern: forms.map { "(?:\($0))" }.joined(separator: "|"), options: .caseInsensitive)
            weekday = try! NSRegularExpression(pattern: "^\(week)\\.?$", options: .caseInsensitive)
        }

        private static func key(_ name: String) -> String {
            CalendarPage.plain(name).lowercased().trimmingCharacters(in: CharacterSet(charactersIn: ". "))
        }

        // MARK: days

        private static let first: UInt32 = 0xE000

        static func index(of scalar: Unicode.Scalar) -> Int? {
            (first..<first + 64).contains(scalar.value) ? Int(scalar.value - first) : nil
        }

        /// The name with every day in it as one mark of Lun's own, so its
        /// commas split nothing and its numbers are no times.
        func marked(_ text: String) -> (text: String, days: [Day]) {
            let source = text as NSString
            var out = "", days: [Day] = [], at = 0
            for match in date.matches(in: text, range: NSRange(location: 0, length: source.length)) where days.count < 60 {
                func group(_ n: Int) -> String? {
                    let range = match.range(at: n)
                    return range.location == NSNotFound ? nil : source.substring(with: range)
                }
                let written = source.substring(with: match.range)
                var day: Day?
                if let d = group(1).flatMap({ Int($0) }), let m = group(2).flatMap({ months[Words.key($0)] }) {
                    day = Day(year: group(3).flatMap { Int($0) }, month: m, day: d, text: written)
                } else if let m = group(4).flatMap({ months[Words.key($0)] }), let d = group(5).flatMap({ Int($0) }) {
                    day = Day(year: group(6).flatMap { Int($0) }, month: m, day: d, text: written)
                } else if let y = group(7).flatMap({ Int($0) }), let m = group(8).flatMap({ Int($0) }), let d = group(9).flatMap({ Int($0) }) {
                    day = Day(year: y, month: m, day: d, text: written)
                } else if let d = group(10).flatMap({ Int($0) }), let m = group(11).flatMap({ Int($0) }), let y = group(12).flatMap({ Int($0) }) {
                    day = Day(year: y, month: m, day: d, text: written)
                }
                guard let day, (1...12).contains(day.month), (1...31).contains(day.day) else { continue }
                out += source.substring(with: NSRange(location: at, length: match.range.location - at))
                out.unicodeScalars.append(Unicode.Scalar(Words.first + UInt32(days.count))!)
                days.append(day)
                at = match.range.location + match.range.length
            }
            return (out + source.substring(from: at), days)
        }

        /// The marks as they were written.
        func expanded(_ text: String, _ days: [Day]) -> String {
            var out = ""
            for scalar in text.unicodeScalars {
                if let at = Words.index(of: scalar), days.indices.contains(at) { out += days[at].text } else { out.unicodeScalars.append(scalar) }
            }
            return out
        }

        /// Nothing but days: no title.
        func bare(_ text: String) -> Bool {
            Part.split(text).allSatisfy { part in
                let left = String(String.UnicodeScalarView(part.text.unicodeScalars.filter { Words.index(of: $0) == nil }))
                    .trimmingCharacters(in: .whitespaces)
                return left.isEmpty || weekday.firstMatch(in: left, range: NSRange(left.startIndex..., in: left)) != nil
            }
        }

        // MARK: times

        private static let spanning: NSRegularExpression = {
            let day = "([\u{E000}-\u{E03F}])"
            let at = #"(?:at|kl\.?|um|à|às|a las|a la|alle(?: ore)?|ore|om|klo)"#
            // 9:00, 09.00, 9h30, 9h, 9 Uhr, 9am, 9:30 p.m.
            let time = #"(\d{1,2})(?:([:.h])(\d{2}))?(?: ?([ap])\.? ?m\.?|( ?(?:uhr|hrs|h|u|uur)))?"#
            let to = #"(?: ?[–—−‑-] ?| (?:to|until|til|till|tot|bis|à|a|al|a las|a la|alle(?: ore)?|às|as|até|até às|do|–) )"#
            let lead = #"(?:(?:from|von|fra|från|de|da|dalle(?: ore)?|das|van|du|desde|desde las|le) )?"#
            let one = "(?:\(day),? ?)?(\(at) )?\(time)(?:,? ?\(day))?"
            return try! NSRegularExpression(pattern: "^\(lead)\(one)\(to)\(one)$", options: .caseInsensitive)
        }()

        /// The whole of a part as two times, nil for anything more, less or
        /// other: "10:00 AM to 10:30 AM", "09:00–10:00", "9 – 10am".
        func span(_ text: String) -> Span? {
            guard let match = Words.spanning.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) else { return nil }
            func group(_ n: Int) -> String? { Range(match.range(at: n), in: text).map { String(text[$0]) } }
            func half(_ n: Int) -> (hour: Int, minute: Int, noon: String?, sure: Bool)? {
                guard let hour = group(n + 2).flatMap({ Int($0) }) else { return nil }
                let minute = group(n + 4).flatMap { Int($0) } ?? 0
                let noon = group(n + 5)?.lowercased()
                guard minute < 60, noon == nil ? hour <= 24 : (1...12).contains(hour) else { return nil }
                return (hour, minute, noon, noon != nil || group(n + 4) != nil || group(n + 6) != nil || group(n + 1) != nil)
            }
            // Each half has eight groups: day, at, hour, mark, minutes, a or
            // p, "Uhr", day.
            guard let a = half(1), let b = half(9), b.sure else { return nil }
            func day(_ n: Int) -> Int? { group(n)?.unicodeScalars.first.flatMap(Words.index) }
            func time(_ hour: Int, _ minute: Int, _ noon: String?) -> Time? {
                guard let noon else { return hour < 24 || minute == 0 ? Time(hour: hour, minute: minute) : nil }
                return Time(hour: hour % 12 + (noon == "p" ? 12 : 0), minute: minute)
            }
            guard let to = time(b.hour, b.minute, b.noon) else { return nil }
            let from: Time
            switch (a.noon, b.noon) {
            case (nil, let noon?):
                // "9 – 10am" and "11 – 1pm": the half of the day the end is
                // in, or the one before it where that would be after it.
                guard (1...12).contains(a.hour), let same = time(a.hour, a.minute, noon),
                      let other = time(a.hour, a.minute, noon == "p" ? "a" : "p") else { return nil }
                from = (same.hour, same.minute) <= (to.hour, to.minute) ? same : other
            // "9am – 10": the page leaves something unsaid.
            case (_?, nil): return nil
            default:
                // "9 – 10" alone is as likely a score.
                guard a.sure || group(15) != nil, let own = time(a.hour, a.minute, a.noon) else { return nil }
                from = own
            }
            return Span(from: from, to: to, fromDay: day(1) ?? day(8), toDay: day(9) ?? day(16))
        }

        // MARK: what is left out

        private static let allDay = ["all day", "all-day", "all day event", "hele dagen", "heldags", "ganztägig", "ganztägiges ereignis",
                                     "ganztägiger termin", "toute la journée", "todo el día", "dia inteiro", "o dia todo", "o dia inteiro",
                                     "tutto il giorno", "hele dag", "de hele dag", "hela dagen", "heldag", "koko päivän", "koko päivä"]
        /// What the sites call an event you said no to, in a part of its own.
        private static let declined = ["declined", "you declined", "avslått", "avslo", "abgelehnt", "refusé", "refusée", "rechazado", "rechazada",
                                       "recusado", "recusada", "rifiutato", "rifiutata", "geweigerd", "afgewezen", "avböjt", "tackat nej",
                                       "afslået", "afvist", "hylätty", "kieltäytynyt"]
        private static let off = ["canceled", "cancelled", "avlyst", "abgesagt", "annulé", "annulée", "cancelado", "cancelada",
                                  "annullato", "annullata", "geannuleerd", "inställt", "inställd", "aflyst", "peruutettu", "peruttu"]

        func leavesOut(_ part: String) -> Bool {
            let part = part.lowercased()
            return Words.allDay.contains(part) || Words.declined.contains(part) || Words.off.contains(part)
        }

        /// Outlook puts it before the title: "Canceled: Team sync".
        func cancelled(_ title: String) -> Bool {
            let title = title.lowercased()
            return Words.off.contains { title == $0 || title.hasPrefix($0 + ":") || title.hasPrefix($0 + " :") }
        }
    }
}
