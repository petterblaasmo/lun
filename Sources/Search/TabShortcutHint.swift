import Combine
import SwiftUI

/// The number of each tab ⌘1–9 goes to, shown on the tabs while ⌘ is held:
/// ⌃, once ⌘1–9 is the spaces' (KeyCombo.holdsTabNumbers).
///
/// Apart from the Browser, and watched by the numbers alone (TabNumber,
/// NumberInPlace): published there, and handed down in the environment, each
/// ⌘C told the whole window twice, and every row, the menus and the tabs
/// across the top were drawn again for numbers nobody had time to see.
@MainActor
final class TabNumbers: ObservableObject {
    /// How long ⌘ is held before they show. A hand on its way to ⌘C, ⌘V or
    /// ⌘T has let go by then, and the numbers would only flash past; one
    /// looking for a tab's number is still there.
    static let delay: TimeInterval = 0.25

    @Published private(set) var shown: [UUID: Int] = [:]
    /// ⌘ is down, and has been for long enough.
    private(set) var up = false
    private var held = false
    private var due: DispatchWorkItem?
    private var following: AnyCancellable?
    private var recounting = false
    private weak var browser: Browser?

    init(of browser: Browser) { self.browser = browser }

    /// ⌘ gone down, or let go of: then they go at once.
    func hold(_ down: Bool, after delay: TimeInterval = TabNumbers.delay) {
        guard down != held else { return }
        held = down
        due?.cancel()
        due = nil
        guard down else { return putDown() }
        guard delay > 0 else { return raise() }
        let work = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated { self?.raise() }
        }
        due = work
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
    }

    private func raise() {
        up = true
        count()
        // A tab closed, moved or folded away with ⌘ still down (⌘W, again
        // and again) numbers the rest anew. The browser says so before it
        // has changed: counted once it is through.
        following = browser?.objectWillChange.sink { [weak self] _ in
            guard let self, !recounting else { return }
            recounting = true
            DispatchQueue.main.async { [weak self] in
                self?.recounting = false
                self?.count()
            }
        }
    }

    private func putDown() {
        up = false
        following = nil
        if !shown.isEmpty { shown = [:] }
    }

    private func count() {
        let now = browser?.tabShortcutNumbers ?? [:]
        if now != shown { shown = now }
    }
}

/// A tab's number, or a folded group's, in its row while ⌘ is held; nothing,
/// and no room taken, the rest of the time.
struct TabNumber: View {
    @ObservedObject var numbers: TabNumbers
    let id: UUID
    /// The air after it, which goes with it.
    var trailing: CGFloat = 0
    /// Its room kept while it isn't there.
    var keepsRoom = false

    var body: some View {
        let _ = Bench.count("tabNumber")
        if let number = numbers.shown[id] {
            TabShortcutNumber(number: number)
                .padding(.trailing, trailing)
        } else if keepsRoom {
            Color.clear.frame(width: 15, height: 15)
        }
    }
}

/// A square's letter, icon or ring, which gives the tab's number its place
/// while ⌘ is held.
struct NumberInPlace: ViewModifier {
    @ObservedObject var numbers: TabNumbers
    let id: UUID
    /// Off where what is there is being used: a letter typed in, a cross.
    var on = true

    func body(content: Content) -> some View {
        let _ = Bench.count("tabNumber")
        if on, let number = numbers.shown[id] {
            TabShortcutNumber(number: number)
        } else {
            content
        }
    }
}

struct TabShortcutNumber: View {
    let number: Int

    var body: some View {
        Text(String(number))
            .font(.system(size: 12, weight: .medium))
            .monospacedDigit()
            .foregroundStyle(Palette.ink.opacity(0.65))
            .frame(width: 15, height: 15)
            .allowsHitTesting(false)
            .accessibilityLabel("\(KeyCombo.spacesOnCommand ? "Control" : "Command") \(number)")
    }
}
