import Foundation

// "new doc" in the address field makes a new Google Doc, "new issue" one in
// Linear: a short fixed list of the addresses those services keep for it.
// They are address commands (AddressCommands.swift) in all but one thing:
// each is only there once you have been to its service, so nobody who
// doesn't use Notion gives "new page" up to it. The words typed whole run on
// Return; part of them is only offered, under what was typed.

struct NewDocument: Equatable, Sendable {
    /// What is typed for it, which names its row too.
    let words: String
    /// The service, as its row says where it goes.
    let service: String
    let url: URL
    /// Where the service lives, whose icon the row wears.
    let site: URL
    /// Any of these in this profile's history offers it, by host without www.
    let hosts: [String]
    /// Other words that find it, but never run it.
    var also = ""

    init(_ words: String, _ service: String, _ address: String, site: String, hosts: [String], also: String = "") {
        self.words = words
        self.service = service
        url = URL(string: "https://" + address)!
        self.site = URL(string: "https://" + site)!
        self.hosts = hosts
        self.also = also
    }

    static let all: [NewDocument] = [
        NewDocument("new doc", "Google Docs", "docs.new", site: "docs.google.com/document/", hosts: docs, also: "document"),
        NewDocument("new sheet", "Google Sheets", "sheets.new", site: "docs.google.com/spreadsheets/", hosts: docs, also: "spreadsheet"),
        NewDocument("new slides", "Google Slides", "slides.new", site: "docs.google.com/presentation/", hosts: docs, also: "presentation"),
        NewDocument("new form", "Google Forms", "forms.new", site: "docs.google.com/forms/", hosts: docs),
        NewDocument("new event", "Google Calendar", "cal.new", site: "calendar.google.com/", hosts: ["calendar.google.com"]),
        NewDocument("new meeting", "Google Meet", "meet.new", site: "meet.google.com/", hosts: ["meet.google.com"]),
        NewDocument("new repo", "GitHub", "github.com/new", site: "github.com/", hosts: ["github.com"], also: "repository"),
        NewDocument("new gist", "GitHub", "gist.new", site: "gist.github.com/", hosts: ["gist.github.com", "github.com"]),
        NewDocument("new issue", "Linear", "linear.new", site: "linear.app/", hosts: ["linear.app"]),
        NewDocument("new page", "Notion", "notion.new", site: "www.notion.so/", hosts: ["notion.so", "app.notion.com", "notion.com"]),
        NewDocument("new design", "Figma", "figma.new", site: "www.figma.com/", hosts: ["figma.com"]),
    ]

    /// Docs, Sheets, Slides and Forms are one site.
    private static let docs = ["docs.google.com"]

    /// Its service is in this profile's history: a look in a set, never a
    /// walk through the pages, as it is asked at every key.
    @MainActor
    func available(in browser: Browser) -> Bool { hosts.contains { browser.history.hasBeen(to: $0) } }

    /// The one whose words are all that was typed.
    @MainActor
    static func typed(_ needle: String, in browser: Browser) -> AddressCommand? {
        all.first { $0.words == needle && $0.available(in: browser) }.map { .document($0) }
    }
}

extension AddressCommand {
    /// Where one that is a place goes. The field takes it there as it takes
    /// any address, so ⌘Return and ⌘T's new tab mean what they do elsewhere.
    var address: URL? {
        if case .document(let new) = self { return new.url }
        return nil
    }
}

extension Suggestion {
    /// The new document this row makes, if that is what it is.
    var newDocument: NewDocument? {
        if case .command(.document(let new)) = kind { return new }
        return nil
    }
}
