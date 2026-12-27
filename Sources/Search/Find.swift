import SwiftUI

/// Find on Page's words, its two switches and what the page last answered
/// (`Browser.seeking`): the find bar watches it, and nothing else has to.
/// One for each time it is opened: closed, the bar keeps the one it was
/// showing while it fades, and the next opens on a new, empty one. Emptied
/// instead, the bar was seen to lose its words and its count and shrink on
/// its way out.
@MainActor
final class FindState: ObservableObject {
    @Published var needle = ""
    @Published var matchCase = false
    @Published var wholeWords = false
    @Published var missed = false
    /// Goes up with every ⌘F, for the field to take the keys.
    @Published var focus: Int
    @Published var result: PageFind.Result?
    /// Whether the bar that comes in next takes the keys: the first with
    /// these words does. One that takes over from another as a peek comes or
    /// goes does only if that one had them (Browser.followFind): with the
    /// caret in the page, it stays there.
    var takesKeys = true
    /// Whether the field has them now, by the bar's own word.
    var hasKeys = false

    /// `focus`: where the one before had got to, so that a bar turned round
    /// on its way out hears the next ⌘F as one more.
    init(focus: Int = 0) { self.focus = focus }

    /// "3 of 17", as the page counted it.
    var status: String? {
        guard !needle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              let result else { return nil }
        guard result.available else { return "Search unavailable" }
        if result.nativeFallback {
            if wholeWords && !result.wholeWordsAvailable { return "Whole words unavailable" }
            return result.found ? "Match found" : "No matches"
        }
        guard let index = result.index, let count = result.count, count > 0 else { return "No matches" }
        return "\(index) of \(count)\(result.more ? "+" : "")"
    }
}

/// Looking for a word on the page. A pill in the top corner, the same white and
/// hairline as everything else that floats, and gone the moment it isn't wanted.
struct FindBar: View {
    /// Not watched: all the bar draws is in `seeking`. Over a split the bar
    /// is in a hosting view of its own (PaneStage), and watching the whole
    /// window from there had SwiftUI draw the window while a change to it
    /// was still being announced: the hidden column, drawn for the `peeking`
    /// it was leaving, stood out with the pointer away and went as it came
    /// to the edge (HiddenColumnFindTests).
    let browser: Browser
    var availableWidth: CGFloat?
    var onPillFrame: ((CGRect) -> Void)? = nil
    /// The words and the page's answer, which `browser` doesn't announce.
    @ObservedObject private(set) var seeking: FindState

    init(browser: Browser, availableWidth: CGFloat? = nil) {
        self.browser = browser
        self.availableWidth = availableWidth
        seeking = browser.seeking
    }

    /// Whether the words are still what is looked for: not once the bar is
    /// closed and on its way out. The field writes its words back as it lets
    /// the keys go, and they would have been the next search's.
    private var open: Bool { seeking === browser.seeking }

    @FocusState private var focused: Bool
    /// The button under the pointer, by its symbol.

    private var narrow: Bool { availableWidth.map { $0 < 330 } ?? false }
    private var fieldWidth: CGFloat {
        guard let availableWidth else { return 140 }
        return max(40, min(140, availableWidth - (narrow ? 80 : 270)))
    }

    var body: some View {
        HStack(spacing: 6) {
            if !narrow {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 12))
                    .foregroundStyle(Palette.muted)
                    .padding(.trailing, 2)
                    .accessibilityHidden(true)
            }
            ZStack(alignment: .leading) {
                if seeking.needle.isEmpty {
                    Text("Find on page")
                        .foregroundStyle(Palette.muted)
                }
                TextField("", text: Binding(get: { seeking.needle }, set: { if open { browser.needle = $0 } }))
                    .textFieldStyle(.plain)
                    .foregroundStyle(Palette.ink)
                    .accessibilityLabel("Find on page")
                    .accessibilityHint("Type text to search this page. Press Return to find the next match, Shift-Return the previous one.")
                    .focused($focused)
                    .onSubmit { browser.look(forward: FindBar.forward(NSApp.currentEvent)) }
            }
            .font(.system(size: 13))
            .frame(width: fieldWidth)

            if let status = seeking.status {
                Text(status)
                    .font(.system(size: 12))
                    .foregroundStyle(seeking.missed ? Palette.danger : Palette.muted)
                    .monospacedDigit()
                    .lineLimit(1)
                    .fixedSize()
                    .accessibilityLabel(status)
                    .accessibilityIdentifier("Find result status")
            }

            if !narrow {
                Rectangle().fill(Palette.rule).frame(width: 1, height: 18).padding(.horizontal, 2)
            }

            // A pane too narrow for them keeps Return and ⇧Return instead.
            if !narrow {
                step("chevron.up", label: "Previous match", help: "Previous Match", shortcut: "edit.findPrevious") {
                    browser.look(forward: false)
                }
                step("chevron.down", label: "Next match", help: "Next Match", shortcut: "edit.findNext") {
                    browser.look(forward: true)
                }
            }

            Menu {
                Toggle("Match case", isOn: Binding(get: { seeking.matchCase }, set: { browser.matchCase = $0 }))
                    .help("Match uppercase and lowercase letters exactly.")
                Toggle("Whole words", isOn: Binding(get: { seeking.wholeWords }, set: { browser.wholeWords = $0 }))
                    .disabled(seeking.result?.nativeFallback == true && !seeking.wholeWords)
                    .help("Match complete words. This option is unavailable for PDF pages.")
            } label: {
                Image(systemName: "ellipsis")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(seeking.matchCase || seeking.wholeWords ? Palette.ink : Palette.muted)
                    .frame(width: 24, height: 24)
                    .contentShape(Rectangle())
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            .accessibilityLabel("Search options")
            .accessibilityHint("Choose whether to match case or whole words.")
            .help("Search options")

            step("xmark", label: "Close Find on Page", help: "Close the find field and clear its selection.") {
                browser.closeFind()
            }
        }
        .padding(.leading, narrow ? 10 : 14)
        .padding(.trailing, 6)
        .frame(height: 40)
        .elevated(.float, in: Capsule())
        .overlay {
            if seeking.missed { Capsule().strokeBorder(Palette.dangerRing, lineWidth: 1) }
        }
        .onGeometryChange(for: CGRect.self, of: { $0.frame(in: .named("find")) }) {
            onPillFrame?($0)
        }
        .padding(.top, 12)
        .padding(.trailing, 12)
        .frame(maxWidth: availableWidth == nil ? nil : .infinity,
               maxHeight: availableWidth == nil ? nil : .infinity, alignment: .topTrailing)
        .coordinateSpace(name: "find")
        .animation(Motion.quick, value: seeking.missed)
        .onAppear { if seeking.takesKeys { focus() } }
        .onChange(of: seeking.focus) { _, _ in focus() }
        .onChange(of: focused) { _, now in seeking.hasKeys = now }
    }

    /// Return goes to the next match and ⇧Return to the one before, as in
    /// Safari (#676): the field's submit doesn't say which, the key that
    /// sent it does.
    static func forward(_ event: NSEvent?) -> Bool {
        !(event?.modifierFlags.contains(.shift) ?? false)
    }

    /// Into the field, and once more a moment later if it didn't take: as
    /// the bar comes in, the field may not be in the window yet, and with
    /// the Mac's keyboard navigation on, the keyboard went to the first
    /// button instead — the back button — until ⌘F was pressed again (#172).
    /// Not once it is closed: the page has the keys then, and the bar is only
    /// fading.
    private func focus() {
        seeking.takesKeys = false
        focused = true
        DispatchQueue.main.async {
            if !focused, open { focused = true }
        }
    }

    private func step(
        _ icon: String,
        label: String,
        help: String,
        shortcut: String? = nil,
        action: @escaping () -> Void
    ) -> some View {
        IconButton(icon, label: label, size: 28, hit: 28, round: true, tint: Palette.ink, wash: Palette.fill, tip: "", action: action)
            .accessibilityHint(help)
            .shortcutHelp(help, shortcut)
    }
}
