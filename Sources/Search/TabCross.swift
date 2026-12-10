import SwiftUI

// The cross at the end of a tab. The pointer anywhere on the tab brings it,
// faint; the pointer on the cross itself puts a key under it, set into the
// end of the tab with its corners following the tab's own, and the rest of
// the tab steps back, so it is seen what a click there takes away. The key
// sinks a little under the press. It answers over all of what takes the
// press, which is never smaller than the key.

/// The key under a cross, and where it lies.
struct CrossKey: Equatable {
    var side: CGFloat
    var corner: CGFloat
    /// From where the cross is laid out to where it is drawn, so the key is
    /// as far from the tab's end as from its top.
    var shift: CGFloat = 0
    /// From the tab's end to the key's far side: what a title keeps clear of.
    var end: CGFloat = 0

    /// The room a tab's round corner leaves: 10 less what the key stands in.
    private static let round: CGFloat = 10

    /// The key of a tab `height` tall whose cross is laid out with its
    /// middle `middle` from the tab's end.
    static func fitted(height: CGFloat, middle: CGFloat, largest: CGFloat = 26) -> CrossKey {
        let side = min(height - 6, largest)
        // A roomy tab's key stands no further in than this from its end, or
        // it would lie on the title.
        let inset = min((height - side) / 2, 5)
        return CrossKey(side: side, corner: max(6, round - inset), shift: middle - inset - side / 2, end: inset + side)
    }
}

/// How the cross looks, at rest and with the pointer on it.
struct CrossFace: View {
    let symbol: String
    var glyph: CGFloat = 9
    var weight: Font.Weight = .semibold
    let key: CrossKey
    /// What it lies on at rest, for one over a site's mark; a line round it.
    var ground: Color = .clear
    var edge: Color = .clear
    let over: Bool
    var pressed = false

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: key.corner, style: .continuous)
        Image(systemName: symbol)
            .font(.system(size: glyph, weight: weight))
            .foregroundStyle(over ? Palette.ink : Palette.muted)
            .frame(width: key.side, height: key.side)
            .background(over ? Palette.fillHover : .clear, in: shape)
            .background(ground, in: shape)
            .overlay(shape.strokeBorder(edge, lineWidth: 0.5))
            .animation(Motion.quick, value: over)
            .modifier(Give(pressed: pressed, to: 0.9))
    }
}

/// The cross where it is pressed: its face drawn while `shown`, and over it
/// `reach`, the larger thing that takes the click. `over` is told to the
/// tab, which steps back for it (View.stepsBack).
struct TabCross<Reach: View>: View {
    let shown: Bool
    let symbol: String
    var glyph: CGFloat = 9
    var weight: Font.Weight = .semibold
    let key: CrossKey
    var ground: Color = .clear
    var edge: Color = .clear
    @Binding var over: Bool
    /// Handed whether the button is down on it, to say.
    @ViewBuilder let reach: (_ pressed: Binding<Bool>) -> Reach

    @State private var pressed = false

    var body: some View {
        ZStack {
            if shown {
                CrossFace(symbol: symbol, glyph: glyph, weight: weight, key: key, ground: ground, edge: edge,
                          over: over, pressed: pressed)
                    .offset(x: key.shift)
                    .transition(.opacity)
            }
        }
        .frame(width: 15, height: 15)
        // An overlay is not laid out, so it can reach past the cross
        // without moving anything.
        .overlay {
            reach($pressed)
                .contentShape(Rectangle())
                .onHover { over = $0 }
        }
        // Gone or put out while the pointer was on it, it may never hear
        // the pointer leave.
        .onChange(of: shown) { _, shown in if !shown { over = false; pressed = false } }
        .onDisappear { over = false }
    }
}

extension View {
    /// What a tab says of itself, stepping back while the pointer is on the
    /// tab's cross.
    func stepsBack(_ back: Bool) -> some View {
        opacity(back ? 0.38 : 1).animation(Motion.quick, value: back)
    }
}
