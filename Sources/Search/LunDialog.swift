import AppKit
import SwiftUI

// A question Lun asks of you: a card of its own on the window it is about,
// in place of the system's alert. Settings', the column's and the command
// bar's card: their ground, their corner and their float, a title, a line
// under it, and the pills. Return answers it, Escape cancels it.
//
// Still a sheet, so the window waits for the answer as it did for an alert,
// and a second question queues behind the first. Without a window, it is
// asked on its own, and the caller waits as it waited for runModal.

/// What is asked, and once answered what was typed, picked or ticked.
@MainActor
final class Question: ObservableObject {
    struct Field {
        var placeholder = ""
        var initial = ""
        /// Typed as dots: a password.
        var secret = false
    }

    struct Choice {
        /// What the choice is of, before it: "Clear:".
        var label: String?
        let options: [String]
        var picked = 0
    }

    /// Words of their own under the question, to read whole and take along:
    /// an address to copy, or a report as it would be sent (Report.swift).
    struct Reading {
        let text: String
        /// What the button that copies it says.
        var copy = "Copy"
        /// Many lines, in the letters code is set in, scrolled past a
        /// screenful, and a wider card for them.
        var long = false
        /// Told when it was copied.
        var copied: @MainActor () -> Void = {}
    }

    /// Something else to do instead, between Cancel and `confirm`: a no to
    /// the question, and then its own doing.
    struct Way {
        let title: String
        let act: @MainActor () -> Void
    }

    /// Something to look at before answering, as quiet words under the
    /// detail: it leaves the question up and unanswered.
    struct Aside {
        let title: String
        /// Given the question's own sheet, to hang what it opens from.
        let show: (NSWindow) -> Void
    }

    let title: String
    let detail: String?
    let aside: Aside?
    let confirm: String
    /// nil: something said, with nothing to answer but `confirm`.
    let cancel: String?
    /// Takes something away for good: `confirm` in Palette.danger.
    let destructive: Bool
    /// Return is Cancel's, for a yes that can't be undone, or one that is
    /// asked when nobody may be reading.
    let returnCancels: Bool
    let icon: NSImage?
    let fields: [Field]
    let check: String?
    /// A second way to say yes, at the row's start. Only a click takes it:
    /// Return stays `confirm`'s.
    let other: String?
    /// The yes was `other`'s.
    private(set) var tookOther = false
    let reading: Reading?
    let way: Way?

    @Published var texts: [String]
    @Published var choice: Choice?
    @Published var checked = false

    /// Answered once, whichever way: a button, a key, or taken down.
    private(set) var answered: Bool?
    fileprivate var done: ((Bool) -> Void)?
    fileprivate weak var window: QuestionSheet?

    init(_ title: String, detail: String? = nil, confirm: String, cancel: String? = "Cancel",
         destructive: Bool = false, returnCancels: Bool = false, icon: NSImage? = nil,
         fields: [Field] = [], choice: Choice? = nil, check: String? = nil, aside: Aside? = nil,
         other: String? = nil, reading: Reading? = nil, way: Way? = nil) {
        self.title = title
        self.detail = detail
        self.aside = aside
        self.confirm = confirm
        self.cancel = cancel
        self.destructive = destructive
        self.returnCancels = returnCancels
        self.icon = icon
        self.fields = fields
        self.check = check
        self.reading = reading
        self.way = way
        self.other = other
        self.texts = fields.map(\.initial)
        self.choice = choice
    }

    /// What was typed in the first field, as typed.
    var text: String { texts.first ?? "" }

    /// Return: what the default answer is.
    func pressReturn() { answer(cancel == nil || !returnCancels) }

    /// Escape: cancelled, or for something said, read.
    func pressEscape() { answer(cancel == nil) }

    func pressOther() {
        guard answered == nil else { return }
        tookOther = true
        answer(true)
    }

    func answer(_ ok: Bool) {
        guard answered == nil else { return }
        answered = ok
        if let window { window.close(answering: ok) }
        let done = done
        self.done = nil
        done?(ok)
    }

    /// The way taken: not what `done` waits for, so it is told no, and the
    /// way is done once the sheet has gone.
    func takeWay() {
        guard answered == nil, let way else { return }
        answer(false)
        way.act()
    }

    /// What it has to read, on the clipboard.
    func copyReading() {
        guard let reading else { return }
        Question.copy(reading.text)
        reading.copied()
    }

    static func copy(_ text: String) {
        board.clearContents()
        board.setString(text, forType: .string)
    }

    /// The clipboard; a test run's own, never what the person beside it copied.
    static let board = Store.testing ? NSPasteboard(name: .init("com.lunbrowser.lun.test.copied")) : .general

    /// Taken down from outside (its tab closed): answered as cancelled.
    func dismiss() { answer(false) }

    /// Asked as a sheet on `window`; on its own, waited for, without one.
    func ask(over window: NSWindow?, then done: @escaping (Bool) -> Void) {
        self.done = done
        let sheet = QuestionSheet(self)
        self.window = sheet
        guard let window else {
            sheet.runAlone()
            return
        }
        sheet.hangsFrom = window
        window.beginSheet(sheet) { _ in }
    }

    /// Asked with nothing on the screen, for a test to answer.
    func wait(_ done: @escaping (Bool) -> Void) { self.done = done }

    /// Let go with its window, unanswered: cancelled, as whoever asked waits
    /// for an answer and WebKit ends the app without one.
    deinit { done?(false) }

    /// Asked on its own and waited for, for a caller that must answer at
    /// once (Quit, a Settings button that ran an alert modally).
    func run() -> Bool {
        var said = false
        done = { said = $0 }
        let sheet = QuestionSheet(self)
        window = sheet
        sheet.runAlone()
        return said
    }
}

/// The sheet the card is drawn in: no frame of the system's, clear round
/// the card, so its shadow and corner are the card's (Elevation, Radius).
final class QuestionSheet: NSPanel {
    let question: Question
    private var alone = false
    /// The window it was asked over, while it waits there behind another
    /// sheet as well as once it is up.
    fileprivate weak var hangsFrom: NSWindow?

    /// Round the card, for its shadow to fall in.
    static let shadowRoom: CGFloat = 28

    init(_ question: Question) {
        self.question = question
        super.init(contentRect: .zero, styleMask: [.borderless], backing: .buffered, defer: false)
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        isReleasedWhenClosed = false
        let host = NSHostingView(rootView: QuestionCard(question: question))
        host.sizingOptions = [.intrinsicContentSize]
        contentView = host
        setContentSize(host.fittingSize)
        initialFirstResponder = host
    }

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    /// Return and Escape are the card's wherever the keys are, a field
    /// included, but not while a word is being composed in one.
    override func sendEvent(_ event: NSEvent) {
        if event.type == .keyDown, event.modifierFlags.intersection([.command, .control, .option]).isEmpty,
           (firstResponder as? NSTextView)?.hasMarkedText() != true {
            switch event.keyCode {
            case 36, 76: return question.pressReturn()
            case 53: return question.pressEscape()
            default: break
            }
        }
        super.sendEvent(event)
    }

    override func cancelOperation(_ sender: Any?) { question.pressEscape() }

    /// Without a window to hang from: in the middle of the screen the
    /// pointer is on, and everything else waits, as for runModal.
    fileprivate func runAlone() {
        alone = true
        let screen = NSScreen.screens.first { $0.frame.contains(NSEvent.mouseLocation) } ?? NSScreen.main
        if let area = screen?.visibleFrame {
            setFrameOrigin(NSPoint(x: area.midX - frame.width / 2, y: area.midY - frame.height / 2 + area.height / 6))
        }
        level = .modalPanel
        _ = NSApp.runModal(for: self)
        // Stopped by something else (a test's fallback, the app ending):
        // taken as cancelled.
        if question.answered == nil { question.answer(false) }
        orderOut(nil)
    }

    fileprivate func close(answering ok: Bool) {
        // What was opened from it to look at (Question.Aside) goes first.
        if let over = attachedSheet {
            endSheet(over)
            over.orderOut(nil)
        }
        if let parent = sheetParent ?? hangsFrom {
            parent.endSheet(self, returnCode: ok ? .OK : .cancel)
        } else if alone, NSApp.modalWindow === self {
            NSApp.stopModal(withCode: ok ? .OK : .cancel)
        }
        orderOut(nil)
    }
}

/// The card itself, apart from its sheet so a test can draw it.
struct QuestionCard: View {
    @ObservedObject var question: Question
    @FocusState private var focus: Int?
    @State private var copied = false

    static let width: CGFloat = 360
    /// With a third button: at 360 the longest of them lost its last word.
    static let wide: CGFloat = 400
    /// With a way beside the two, whose words are longer; and with lines of
    /// code to read.
    static let wider: CGFloat = 440
    static let reading: CGFloat = 600

    private var width: CGFloat {
        if question.reading?.long == true { return Self.reading }
        if question.way != nil { return Self.wider }
        return question.other == nil ? Self.width : Self.wide
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            if let icon = question.icon {
                Image(nsImage: icon)
                    .resizable()
                    .frame(width: 32, height: 32)
            }
            VStack(alignment: .leading, spacing: 4) {
                Text(question.title)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Palette.ink)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityAddTraits(.isHeader)
                if let detail = question.detail, !detail.isEmpty {
                    // A page's message can be long: it scrolls past a
                    // screenful rather than pushing the buttons off it.
                    ScrollView {
                        Text(detail)
                            .font(.system(size: 13))
                            .foregroundStyle(Palette.muted)
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .frame(maxHeight: 240)
                    .fixedSize(horizontal: false, vertical: true)
                }
            }
            if let aside = question.aside {
                TextLink(aside.title, size: 13) {
                    if let sheet = question.window { aside.show(sheet) }
                }
            }
            if !question.fields.isEmpty {
                VStack(spacing: 8) {
                    ForEach(question.fields.indices, id: \.self) { index in
                        field(index)
                    }
                }
            }
            if question.choice != nil { choice }
            if let words = question.reading {
                if words.long { page(words) } else { line(words) }
            }
            if let check = question.check {
                Ticked(check, on: $question.checked)
            }
            HStack(spacing: 8) {
                if let words = question.reading, words.long {
                    Pill(copied ? "Copied" : words.copy, large: true, action: copy)
                }
                if let other = question.other {
                    Pill(other, large: true) { question.pressOther() }
                }
                Spacer(minLength: 0)
                if let cancel = question.cancel {
                    Pill(cancel, filled: question.returnCancels, large: true) { question.answer(false) }
                }
                if let way = question.way {
                    Pill(way.title, large: true) { question.takeWay() }
                }
                if question.destructive {
                    Pill(question.confirm, tint: Palette.danger, large: true) { question.answer(true) }
                } else {
                    Pill(question.confirm, filled: question.cancel == nil || !question.returnCancels, large: true) {
                        question.answer(true)
                    }
                }
            }
        }
        .padding(18)
        .frame(width: width)
        .elevated(.float, in: RoundedRectangle(cornerRadius: Radius.panel, style: .continuous))
        .padding(QuestionSheet.shadowRoom)
        .onAppear {
            guard !question.fields.isEmpty else { return }
            // Once the sheet has the keys: asked for before, it is lost. The
            // first box with nothing in it: a name already there is done.
            DispatchQueue.main.async { focus = question.texts.firstIndex(where: \.isEmpty) ?? 0 }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(question.title)
    }

    private func copy() {
        question.copyReading()
        copied = true
    }

    /// One line to take along, in a field's fill, with what copies it.
    private func line(_ words: Question.Reading) -> some View {
        HStack(spacing: 8) {
            Text(words.text)
                .font(.system(size: 13))
                .foregroundStyle(Palette.ink)
                .textSelection(.enabled)
            Spacer(minLength: 8)
            TextLink(copied ? "Copied" : words.copy, action: copy)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .background(Palette.fill, in: RoundedRectangle(cornerRadius: Radius.card, style: .continuous))
    }

    /// Lines of code, whole: they wrap rather than run out of sight, and
    /// scroll past what the card has room for.
    private func page(_ words: Question.Reading) -> some View {
        ScrollView {
            Text(words.text)
                .font(.system(size: 12, design: .monospaced))
                .lineSpacing(2)
                .foregroundStyle(Palette.ink)
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(12)
        }
        .frame(height: 280)
        .background(Palette.fill, in: RoundedRectangle(cornerRadius: Radius.card, style: .continuous))
        .clipShape(RoundedRectangle(cornerRadius: Radius.card, style: .continuous))
    }

    /// Settings' field: the fill, a card's corner, no ring.
    private func field(_ index: Int) -> some View {
        let field = question.fields[index]
        let text = Binding(get: { question.texts[index] }, set: { question.texts[index] = $0 })
        return ZStack(alignment: .leading) {
            if text.wrappedValue.isEmpty {
                Text(field.placeholder)
                    .foregroundStyle(Palette.muted)
                    .allowsHitTesting(false)
            }
            Group {
                if field.secret {
                    SecureField("", text: text)
                } else {
                    TextField("", text: text)
                }
            }
            .textFieldStyle(.plain)
            .foregroundStyle(Palette.ink)
            .focused($focus, equals: index)
            .accessibilityLabel(field.placeholder)
        }
        .font(.system(size: 13))
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .background(Palette.fill, in: RoundedRectangle(cornerRadius: Radius.card, style: .continuous))
    }

    @ViewBuilder private var choice: some View {
        if let choice = question.choice {
            HStack(spacing: 8) {
                if let label = choice.label {
                    Text(label)
                        .font(.system(size: 13))
                        .foregroundStyle(Palette.ink)
                }
                ChoiceMenu(options: choice.options, picked: Binding(
                    get: { question.choice?.picked ?? 0 },
                    set: { question.choice?.picked = $0 }
                ))
            }
        }
    }
}

/// One of a few, in a menu under a field's fill: the Mac's menu, Lun's
/// button.
private struct ChoiceMenu: View {
    let options: [String]
    @Binding var picked: Int
    @State private var hovering = false

    var body: some View {
        Menu {
            ForEach(options.indices, id: \.self) { index in
                Button(options[index]) { picked = index }
            }
        } label: {
            HStack(spacing: 6) {
                Text(options.indices.contains(picked) ? options[picked] : "")
                    .font(.system(size: 13))
                    .foregroundStyle(Palette.ink)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Spacer(minLength: 4)
                Image(systemName: "chevron.up.chevron.down")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(Palette.muted)
            }
            .padding(.horizontal, 10)
            .frame(height: 30)
            .background(hovering ? Palette.fillHover : Palette.fill,
                        in: RoundedRectangle(cornerRadius: Radius.card, style: .continuous))
            .contentShape(RoundedRectangle(cornerRadius: Radius.card, style: .continuous))
        }
        .menuStyle(.button)
        .menuIndicator(.hidden)
        .buttonStyle(Gives(to: 0.98))
        .hovers($hovering)
    }
}
