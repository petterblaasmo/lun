import SwiftUI

// The article's own corner: how large its text is, in which letters and on
// what ground (Reader.worn). Chosen on an article and worn by every one
// after it; there is no row in Settings for any of it.
//
// One small button, and the choices in a card under it. A button is as much
// as there is room for beside the text in a narrow window and in one half
// of a split, where the sheet keeps the text clear of it (Reader.room): the
// choices laid out in the corner themselves would lie over what is read.

/// The button, in the article's corner while it is up, with reading mode
/// following the window (Preferences.readerFollowsLook). Quiet until the
/// pointer comes to it.
struct ReaderLook: View {
    let tab: Tab
    /// The keys themselves are watched, so an article beside this one, and
    /// one in another window, changes with it.
    @AppStorage(Reader.lookKey, store: Store.settings) private var ground = Reader.Ground.system
    @AppStorage(Reader.faceKey, store: Store.settings) private var face = Reader.Face.serif
    @AppStorage(Reader.sizeKey, store: Store.settings) private var size = Reader.usualSize
    @State private var open = false
    @State private var hovering = false
    @Environment(\.colorScheme) private var window

    var body: some View {
        Button { open.toggle() } label: {
            Image(systemName: "textformat")
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(Palette.ink)
                .frame(width: Self.width, height: Self.width)
                // Ink let through, so it is right on white, paper and dark.
                .background(open || hovering ? Palette.fill : .clear,
                            in: RoundedRectangle(cornerRadius: Radius.row, style: .continuous))
                .contentShape(Rectangle())
        }
        .buttonStyle(Gives())
        .help(Self.name)
        .accessibilityLabel(Self.name)
        .popover(isPresented: $open, hangingFrom: .bottom) {
            // In the window's colours, as the popover round it is.
            ReaderChoices().environment(\.colorScheme, window)
        }
        // In the article's colours, which may not be the window's.
        .environment(\.colorScheme, ground == .system ? window : ground == .dark ? .dark : .light)
        .opacity(open || hovering ? 1 : 0.55)
        .hovers($hovering)
        .padding(Self.margin)
        // An article read in another tab may have changed this since: what
        // is kept is what it wears when it comes back.
        .onAppear(perform: wear)
        .onChange(of: ground) { _, _ in wear() }
        .onChange(of: face) { _, _ in wear() }
        .onChange(of: size) { _, _ in wear() }
    }

    static let name = "Text and Colour"
    static let width: CGFloat = 28
    /// From the page's top and its right edge. With the button's width it
    /// is less than Reader.room (ReaderLookTests).
    static let margin: CGFloat = 14

    private func wear() {
        tab.built?.callInSearch(Reader.change, arguments: Reader.worn)
    }
}

/// What the button opens: the text's size, its letters and its ground.
/// Each changes the article behind it at once.
struct ReaderChoices: View {
    @AppStorage(Reader.lookKey, store: Store.settings) private var ground = Reader.Ground.system
    @AppStorage(Reader.faceKey, store: Store.settings) private var face = Reader.Face.serif
    @AppStorage(Reader.sizeKey, store: Store.settings) private var size = Reader.usualSize

    var body: some View {
        VStack(spacing: 8) {
            sizes
            Segmented(options: Reader.Face.allCases.map { ($0, $0.title) }, selection: $face, wide: true)
                .accessibilityElement(children: .contain)
                .accessibilityLabel("Letters")
            Segmented(options: Reader.Ground.allCases.map { ($0, $0.symbol) }, selection: $ground, wide: true,
                      symbols: \.title)
                .accessibilityElement(children: .contain)
                .accessibilityLabel("Background")
        }
        .padding(12)
        .frame(width: 212)
        .popoverGround()
    }

    /// In the track the two choices under it have. The letter in the middle
    /// is the size the text starts at, and goes back to it.
    private var sizes: some View {
        HStack(spacing: 2) {
            Step(letter: "A−", points: 12, name: "Smaller text", size: size, to: Reader.size(size, steps: -1)) { size = $0 }
            Step(letter: "A", points: 14, name: "Usual text size", size: size, to: Reader.usualSize) { size = $0 }
            Step(letter: "A+", points: 16, name: "Larger text", size: size, to: Reader.size(size, steps: 1)) { size = $0 }
        }
        .padding(2)
        .background(Palette.fill, in: RoundedRectangle(cornerRadius: Radius.row, style: .continuous))
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Text size")
    }

    /// One press of the size: dimmed where it has nowhere to go, at either
    /// end, or already at the usual one.
    private struct Step: View {
        let letter: String
        let points: CGFloat
        let name: String
        let size: Int
        let to: Int
        let pick: (Int) -> Void
        @State private var hovering = false

        var body: some View {
            Button { pick(to) } label: {
                Text(letter)
                    .font(.system(size: points, weight: .medium))
                    .foregroundStyle(Palette.ink)
                    .frame(maxWidth: .infinity)
                    .frame(height: 26)
                    .background(hovering && to != size ? Palette.fill : .clear,
                                in: RoundedRectangle(cornerRadius: Radius.control, style: .continuous))
                    .contentShape(Rectangle())
            }
            .buttonStyle(Gives(to: 0.96))
            .hovers($hovering)
            .disabled(to == size)
            .help(name)
            .accessibilityLabel(name)
            // What it is now, said again as it changes under the press.
            .accessibilityValue("\(size * 100 / Reader.usualSize) percent")
        }
    }
}
