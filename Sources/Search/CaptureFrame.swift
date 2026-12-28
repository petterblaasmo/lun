import AppKit
import SwiftUI

// Frame, in Capture…'s bar: the picture taken with round corners and a
// shadow, on a wash of the space's colour, ready to be shown to someone, as
// Arc's framed captures were. One look and nothing to set: with Frame lit an
// area, an element or the page as you see it comes out framed, and it is off
// again the next time. Drawn here from the picture itself; the page and the
// desktop's picture have no part in it.

@MainActor
enum CaptureFrame {
    /// The wash behind the picture, from its lightest corner to its deepest.
    struct Wash: Equatable {
        var colours: [OKLab]
        var angle: Double = SpaceGradient.defaultAngle

        /// The same in CSS, for the button in the page's bar.
        var css: String {
            let stops = colours.count > 1 ? colours : colours + colours
            return "linear-gradient(\(Int(angle))deg, \(stops.map(\.hex).joined(separator: ", ")))"
        }
    }

    /// The space's colour or gradient, else the site's, off its icon; a
    /// quiet grey when neither has any. Solid, where the window wears only
    /// a share of it: here nothing has to be read on it.
    static func wash(space look: SpaceLook?, icon: NSImage?, dark: Bool) -> Wash {
        let tone: (OKLab) -> OKLab = { SpaceStrength.vivid.tone($0, dark: dark) }
        /// One colour, lit from the corner the gradients start in.
        func lit(_ colour: OKLab) -> Wash {
            Wash(colours: [OKLab(L: colour.L + 0.07, a: colour.a * 0.8, b: colour.b * 0.8),
                           OKLab(L: colour.L - 0.05, a: colour.a, b: colour.b)])
        }
        switch look {
        case .gradient(let gradient)? where gradient.usable:
            return Wash(colours: gradient.drawn.map(tone), angle: gradient.angle)
        case .own(let colour)?:
            return lit(tone(colour))
        case .colour(let at)? where Spaces.colours.indices.contains(at):
            if let c = NSColor(Spaces.colours[at]).usingColorSpace(.sRGB) {
                return lit(tone(OKLab(r: c.redComponent, g: c.greenComponent, b: c.blueComponent)))
            }
        default: break
        }
        if let colour = icon.flatMap(colour(of:)) { return lit(tone(colour)) }
        return lit(OKLab(lightness: dark ? 0.34 : 0.86, chroma: 0.008, hue: 260))
    }

    /// An icon's colour: the mean of its colourful parts, so a red mark on
    /// white is red and not pink. Nil for one in black, white and grey.
    static func colour(of icon: NSImage) -> OKLab? {
        guard !icon.isTemplate, let cells = PinColour.measure(icon)?.colours else { return nil }
        let strong = cells.filter { $0.chroma > 0.05 }
        guard strong.count * 6 >= cells.count else { return nil }
        let n = Double(strong.count)
        let mean = OKLab(L: strong.map(\.L).reduce(0, +) / n, a: strong.map(\.a).reduce(0, +) / n, b: strong.map(\.b).reduce(0, +) / n)
        // Every colour at once has a grey mean: the strongest speaks for it.
        return (mean.chroma > 0.05 ? mean : strong.max { $0.chroma < $1.chroma })?.held
    }

    /// The room round a picture of `size`: a part of its longer side, never
    /// so little that the shadow is cut nor so much that it is a poster.
    nonisolated static func margin(_ size: CGSize) -> CGFloat {
        min(max((max(size.width, size.height) * 0.07).rounded(), 36), 96)
    }

    /// The card's corners: less round on something as small as a button.
    nonisolated static func corner(_ size: CGSize) -> CGFloat {
        min(Radius.float, min(size.width, size.height) / 4)
    }

    /// `image` in its frame, pixel for pixel as it was taken. Nil if it
    /// can't be drawn, and the picture is kept as it is.
    static func framed(_ image: NSImage, on wash: Wash, dark: Bool) -> NSImage? {
        guard let cg = image.cgImage(forProposedRect: nil, context: nil, hints: nil),
              image.size.width >= 1, image.size.height >= 1 else { return nil }
        let scale = CGFloat(cg.width) / image.size.width
        let margin = margin(image.size)
        let size = CGSize(width: image.size.width + margin * 2, height: image.size.height + margin * 2)
        let wide = Int((size.width * scale).rounded()), high = Int((size.height * scale).rounded())
        guard let srgb = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(data: nil, width: wide, height: high, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: srgb, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        let renderer = ImageRenderer(content: Card(picture: cg, scale: scale, size: image.size, margin: margin, wash: wash)
            .environment(\.colorScheme, dark ? .dark : .light))
        // Into a bitmap of our own: a long page's is taller than the
        // renderer makes one.
        renderer.render(rasterizationScale: scale) { _, draw in
            context.scaleBy(x: scale, y: scale)
            draw(context)
        }
        return context.makeImage().map { NSImage(cgImage: $0, size: size) }
    }

    private struct Card: View {
        let picture: CGImage
        let scale: CGFloat
        let size: CGSize
        let margin: CGFloat
        let wash: Wash

        var body: some View {
            let shape = RoundedRectangle(cornerRadius: corner(size), style: .continuous)
            Image(decorative: picture, scale: scale)
                .clipShape(shape)
                // The higher one where there is room for its shadow.
                .elevated(margin >= 80 ? .overlay : .float, in: shape)
                .padding(margin)
                .background { ground }
        }

        private var ground: some View {
            let whole = CGSize(width: size.width + margin * 2, height: size.height + margin * 2)
            let ends = SpaceGradient(colours: [], angle: wash.angle).points(frame: CGRect(origin: .zero, size: whole), room: .zero)
            // Mixed as a space's own gradient is (SpaceGradient.stops).
            let stops = (0..<24).map { step -> Gradient.Stop in
                let t = Double(step) / 23
                let (r, g, b) = OKLab.along(wash.colours, at: t).srgb
                return Gradient.Stop(color: Color(.sRGB, red: r, green: g, blue: b), location: t)
            }
            return LinearGradient(stops: stops, startPoint: ends.start, endPoint: ends.end)
        }
    }
}

extension Browser {
    /// The wash a capture of `tab` is framed on, in this window.
    func captureWash(for tab: Tab) -> CaptureFrame.Wash {
        CaptureFrame.wash(space: wash, icon: tab.icon, dark: framesDark)
    }

    /// `image` framed if Frame was lit, or as it is.
    func framed(_ image: NSImage, _ choice: SnapGeometry.Choice, of tab: Tab) -> NSImage {
        guard choice.framed else { return image }
        return CaptureFrame.framed(image, on: captureWash(for: tab), dark: framesDark) ?? image
    }

    private var framesDark: Bool {
        (window?.effectiveAppearance ?? NSApp.effectiveAppearance).bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
    }
}
