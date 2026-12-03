import AppKit

// A key a page takes for itself, pressed again at once, is Lun's (#683,
// #744), as in Arc. A page has most of Lun's keys first (ContentView.
// pageFirst): Google Docs keeps ⌘S, Slack and Notion keep others, and the
// key did nothing in Lun, with nothing to say why. Making Lun's keys win
// outright would take them from every editor that uses them, and a switch
// for it would be one more row in Settings, so the page still gets every
// first press. When WebKit doesn't hand that press back, the page used it,
// and a line says the second press is Lun's; a second press of the same key
// within `within` runs Lun's command and never reaches the page.
//
// Not for keys people press over and over on purpose: undo, find next,
// zoom, indent and outdent, paste. Pressed twice there, the second press is
// meant for the page as much as the first. Nor for the arrows, which move
// the caret in a text box and are never handed back from one.

@MainActor
final class PressAgain {
    static let shared = PressAgain()

    /// How long after the first press a second one is still Lun's.
    static let within: TimeInterval = 1.5
    /// How long WebKit has to hand a press back before the page is taken
    /// to have used it. Its answer comes in a few milliseconds.
    static let answer: TimeInterval = 0.25

    /// Who a press is for: the page, Lun, or nobody — the first of a pair
    /// whose second was Lun's, handed back by WebKit only after that.
    enum Turn: Equatable { case page, search, spent }

    /// The last press handed to the page, until WebKit hands it back.
    private var handed: NSEvent?
    /// The first press of a pair the second answered.
    private var spent: NSEvent?
    /// The line up for the last press the page used, to take it back once
    /// the second press has done what it said.
    private(set) var line: String?

    init() {}

    /// Decides a press that goes to the page first. `counts` is whether a
    /// second press of it may be Lun's (see `command(for:)`).
    func turn(_ event: NSEvent, counts: Bool) -> Turn {
        if let spent, PageView.same(spent, event) {
            self.spent = nil
            return .spent
        }
        if let handed, PageView.same(handed, event) {
            self.handed = nil
            return .search
        }
        if counts, let handed, Self.again(event, after: handed) {
            self.handed = nil
            spent = handed
            return .search
        }
        handed = event
        return .page
    }

    /// Whether the page still has `event`: WebKit hasn't handed it back.
    func holds(_ event: NSEvent) -> Bool {
        handed.map { PageView.same($0, event) } ?? false
    }

    /// The line for a press the page used, kept to be taken back later.
    func said(_ text: String) { line = text }

    /// The same key, pressed afresh soon enough: never a key held down,
    /// whose repeats are one press.
    static func again(_ event: NSEvent, after first: NSEvent) -> Bool {
        let mask: NSEvent.ModifierFlags = [.command, .shift, .option, .control]
        let gap = event.timestamp - first.timestamp
        return !event.isARepeat && !first.isARepeat && event.keyCode == first.keyCode
            && event.modifierFlags.intersection(mask) == first.modifierFlags.intersection(mask)
            && gap > 0 && gap <= within
    }

    /// The keys pressed again and again on purpose (see above).
    private static let repeated: Set<String> = ["z", "g", "+", "-", "0", "[", "]", "v"]

    /// The command of Lun's a second press of `combo` runs, if it may.
    static func command(for combo: KeyCombo) -> Command? {
        guard combo.command, !combo.control, !combo.movesCaret, !repeated.contains(combo.key) else { return nil }
        return Command.all.first { ShortcutStore.shared.key(for: $0.id) == combo }
    }

    /// "Google uses ⌘S. Press again for Hide Sidebar or Tab Bar"
    static func words(host: String?, combo: KeyCombo, command: Command) -> String {
        let who = host.flatMap { $0.isEmpty ? nil : Boost.siteName($0) } ?? "This page"
        var title = command.title
        if title.hasSuffix("…") { title.removeLast() }
        return "\(who) uses \(combo.display). Press again for \(title)"
    }
}
