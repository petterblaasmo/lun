import SwiftUI

// The cross at the end of a tab. The pointer anywhere on the tab brings it;
// the pointer on the cross itself darkens its disc, takes the glyph to ink
// and grows it a little, so a click there is seen to close the tab before
// it is made. It answers over all of what takes the press, which is larger
// than what is drawn.

/// How the cross looks, at rest and with the pointer on it.
struct CrossFace: View {
    let symbol: String
    var glyph: CGFloat = 8
    var weight: Font.Weight = .semibold
    /// At rest; under the pointer it is ink.
    var tint: Color = Palette.muted
    /// What it lies on at rest. Clear for one that is only a glyph until it
    /// is pointed at.
    var ground: Color = Palette.fill
    /// A line round the disc, for one that lies over a site's mark.
    var edge: Color = .clear
    var side: CGFloat = 15
    let over: Bool

    /// How far it grows under the pointer.
    static let grown: CGFloat = 1.15

    var body: some View {
        Image(systemName: symbol)
            .font(.system(size: glyph, weight: weight))
            .foregroundStyle(over ? Palette.ink : tint)
            .frame(width: side, height: side)
            // On top of the ground, not in its place: fillHover alone is too
            // small a step from fill to notice on something this small.
            .background(over ? Palette.fillHover : .clear, in: Circle())
            .background(ground, in: Circle())
            .overlay(Circle().strokeBorder(edge, lineWidth: 0.5))
            .scaleEffect(over && !Motion.reduced ? Self.grown : 1)
            .animation(Motion.quick, value: over)
    }
}

/// The cross where it is pressed: `face` drawn while `shown`, and over it
/// `reach`, the larger thing that takes the click.
struct TabCross<Reach: View>: View {
    let shown: Bool
    let face: (_ over: Bool) -> CrossFace
    @ViewBuilder let reach: () -> Reach

    @State private var over = false

    var body: some View {
        ZStack {
            if shown { face(over).transition(.opacity) }
        }
        .frame(width: 15, height: 15)
        // An overlay is not laid out, so it can reach past the cross
        // without moving anything.
        .overlay {
            reach()
                .contentShape(Rectangle())
                .onHover { over = $0 }
        }
    }
}
