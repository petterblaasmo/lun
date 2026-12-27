import AppKit
import SystemConfiguration

// What a person tells us. Lun has no server and reports nothing by itself,
// so what goes wrong on somebody's Mac is known only when they say so: Send
// Feedback here, and the report of a crash (CrashReport.swift). One rule for
// all of them: every word is on screen before it goes anywhere, and it leaves
// as a draft, an email or an issue on GitHub, that they send themselves.

/// A report Lun wrote and a person may send: shown whole first (`show`), and
/// sent as shown. The one kind there is: a new report is a text of its own,
/// not a way of its own to show or send it.
struct Report: Equatable {
    /// Over the text on the sheet: "Crash Report".
    let title: String
    /// Under it: what was left out, and that nothing has gone anywhere.
    let line: String
    /// The email's subject, and the issue's title.
    let subject: String
    /// First in the text, with room under it for the answer.
    let ask: String
    /// What Lun knows, one thing a line.
    let facts: String

    /// All of it, as it is shown and as it goes.
    var text: String { ask + "\n\n\n" + facts }

    var email: MailDraft { MailDraft(to: [Feedback.address], subject: subject, body: text) }

    /// The facts are fenced as code: GitHub reads a page of Markdown, and an
    /// image's `<uuid>` or a method's `-[…]` would be gone from it.
    var issue: URL { Feedback.issue(title: subject, body: ask + "\n\n\n```\n" + facts + "\n```\n") }

    /// Whether it goes whole every way it can: what is too long for an
    /// address is cut on the way (MailDraft.fitted), and the text sent would
    /// not be the one that was read. Whoever writes a report shortens it
    /// until this is so.
    var fits: Bool { Feedback.fits(email) && Feedback.fits(issue) }

    /// Shown on a sheet: all of it to read and copy, and the two ways to
    /// send it, over `window` or the one in front (Feedback.asking). `sent`
    /// once a draft was opened, or the text copied.
    @MainActor
    func show(over window: NSWindow? = nil, sent: @escaping () -> Void = {}) {
        let question = question(sent: sent)
        question.ask(over: window ?? Feedback.asking) { [email] ok in
            guard ok else { return }
            Feedback.write(email)
            sent()
        }
    }

    @MainActor
    func question(sent: @escaping () -> Void = {}) -> Question {
        Question(title, detail: line, confirm: "Send by Email", cancel: "Close",
                 reading: .init(text: text, long: true, copied: sent),
                 other: .init(title: "Open an Issue on GitHub") { [issue] in
                     Feedback.open(issue)
                     sent()
                 })
    }
}

/// Send Feedback, and what every report is sent with.
enum Feedback {
    static let address = "hello@lunbrowser.com"
    static let issues = "https://github.com/petterblaasmo/lun/issues/new"

    /// The two ways, and the address to copy for whoever has no mail app set
    /// up: the draft would open that app's first questions instead.
    @MainActor
    static func question() -> Question {
        Question("Send Feedback",
                 detail: "Write an email, or open an issue if you have a GitHub account. An issue can be read by everyone. Nothing is sent until you send it.",
                 confirm: "Write an Email",
                 reading: .init(text: address, copy: "Copy Address"),
                 other: .init(title: "Open an Issue on GitHub") { open(issue(about: Machine.system)) })
    }

    /// The email: room to write in, and under it what is always asked for
    /// first. The extensions' names are there to be read, and taken out,
    /// before it is sent; as many as fit are named, and the rest counted.
    static func email(version: String, build: Int, system: String, chip: String, extensions: [String]?) -> MailDraft {
        var facts = ["Lun \(version), build \(build)", "macOS \(system)", chip]
        guard let extensions else { return draft(version, facts) }
        guard !extensions.isEmpty else {
            facts.append("Extensions: none")
            return draft(version, facts)
        }
        let names = extensions.map { name in
            String(name.components(separatedBy: .newlines).joined(separator: " ").prefix(60))
        }
        for count in stride(from: min(names.count, 40), through: 0, by: -1) {
            let rest = names.count - count
            let named = names.prefix(count).joined(separator: ", ")
            let line = count == 0 ? "\(rest) on" : named + (rest > 0 ? ", and \(rest) more" : "")
            let whole = draft(version, facts + ["Extensions: \(line)"])
            if fits(whole) { return whole }
        }
        return draft(version, facts)
    }

    private static func draft(_ version: String, _ facts: [String]) -> MailDraft {
        MailDraft(to: [address], subject: "Feedback on Lun \(version)", body: "\n\n\n—\n" + facts.joined(separator: "\n"))
    }

    /// A draft issue that already knows what build this is.
    static func issue(about system: String) -> URL {
        issue(body: "\n\n—\nLun \(Updater.version), build \(Updater.build), macOS \(system)")
    }

    /// Every value encoded down to the plainest letters: a `+` left as it
    /// is comes out a space at the other end.
    static func issue(title: String = "", body: String) -> URL {
        let fields = [("title", title), ("body", body)].filter { !$0.1.isEmpty }
            .map { "\($0.0)=\(MailDraft.encode($0.1))" }
        return URL(string: issues + "?" + fields.joined(separator: "&"))!
    }

    /// Whole in every webmail there is to choose, and in a mailto:.
    static func fits(_ draft: MailDraft) -> Bool {
        draft.mailto.utf8.count <= MailDraft.maxLength && Webmail.allCases.allSatisfy { mail in
            guard let whole = mail.compose(exactly: draft) else { return true }
            return whole.absoluteString.utf8.count <= MailDraft.maxLength
        }
    }

    /// Whole on GitHub, signed in or not: signed out, it sends you to sign
    /// in with this address inside that one, encoded once more.
    static func fits(_ issue: URL) -> Bool {
        ("https://github.com/login?return_to=" + MailDraft.encode(issue.absoluteString)).utf8.count <= MailDraft.maxLength
    }

    /// The window to ask on: the one in front, or one brought back when
    /// none is in sight (Help is there with every window closed).
    @MainActor
    static var asking: NSWindow? {
        if let window = Links.window, window.isVisible || Store.testing { return window }
        let browser = Browsers.ensureWindow()
        Links.stage.present(browser)
        return browser.window
    }

    @MainActor
    static func write(_ draft: MailDraft) {
        guard !Mail.write(draft) else { return }
        // No app for email on this Mac at all: the words aren't lost.
        Question.copy(draft.body)
        Browsers.front?.announce("No app for email here. The text is copied, for \(address)")
    }

    @MainActor
    static func open(_ issue: URL) {
        if Store.testing { Mail.seen.append("feedback: " + issue.absoluteString) }
        Links.stage.forward(Links.land(issue))
    }
}

/// This Mac, as a report names it: what macOS and what chip, and nothing
/// that tells one Mac from another.
enum Machine {
    /// "26.6 (25G70)".
    static var system: String { tidy(ProcessInfo.processInfo.operatingSystemVersionString) }

    /// macOS says "Version 26.6 (Build 25G70)".
    static func tidy(_ said: String) -> String {
        said.replacingOccurrences(of: "Version ", with: "").replacingOccurrences(of: "Build ", with: "")
    }

    /// "Apple M4 Pro", or that this is the Intel build on Apple silicon,
    /// where the chip gives another name.
    static var chip: String {
        var translated: Int32 = 0
        var size = MemoryLayout<Int32>.size
        if sysctlbyname("sysctl.proc_translated", &translated, &size, nil, 0) == 0, translated == 1 {
            return "Apple silicon, with the Intel build of Lun"
        }
        size = 0
        guard sysctlbyname("machdep.cpu.brand_string", nil, &size, nil, 0) == 0, size > 1 else { return "Unknown chip" }
        var name = [CChar](repeating: 0, count: size)
        guard sysctlbyname("machdep.cpu.brand_string", &name, &size, nil, 0) == 0 else { return "Unknown chip" }
        return String(cString: name)
    }

    /// What the person here and their Mac are called, for a report to leave
    /// out (Scrub). Read from this Mac alone, asking no network for a name.
    static var names: [String] {
        let person = NSFullUserName()
        var host = [CChar](repeating: 0, count: 256)
        gethostname(&host, host.count - 1)
        let network = String(cString: host)
        return [NSUserName(), person, network, network.components(separatedBy: ".")[0],
                (SCDynamicStoreCopyComputerName(nil, nil) as String?) ?? ""]
            + person.components(separatedBy: " ")
    }

    /// The extensions that are on, by name; nil before macOS 15.4, which has none.
    @MainActor
    static var extensions: [String]? {
        guard #available(macOS 15.4, *) else { return nil }
        return Extensions.front.installed.filter(\.enabled).map(\.name)
    }
}
