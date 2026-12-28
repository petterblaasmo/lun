import AppKit
import SwiftUI

/// Pinned squares in colour (issue 380): the squares at the top of the
/// column as Arc had them. A sleeping square keeps its icon at full
/// strength, and the live one is a solid card with a thin edge in its
/// icon's own colours: red round a red icon, a sparkle's colours running
/// round it.
///
/// The edge is the icon itself, its transparent margins trimmed, stretched
/// over the square and blurred, of which only the rim shows: so each side
/// of the square wears the colours at that side of the icon. Measured once
/// per icon and kept while the icon lives, as a small picture that the
/// square only scales; nothing is worked out as it is drawn, hovered or
/// moved.
@MainActor
enum PinColour {
    /// As wide as a rule or the ring round a chosen square.
    static let width: CGFloat = 1

    /// The rim's colours for a light window and a dark one, as pictures of
    /// `grid` by `grid` to be stretched over the square.
    struct Rim {
        let light: CGImage
        let dark: CGImage
    }

    /// The rim made from `icon`; nil for none, a template symbol, or one
    /// with nothing drawn in it: those get the grey edge.
    static func rim(for icon: NSImage?) -> Rim? {
        guard let icon, !icon.isTemplate else { return nil }
        // Held to the grey edge, which Increase Contrast moves.
        let more = Contrast.more
        if let kept = rims.object(forKey: icon), kept.more == more { return kept.rim }
        let rim = measure(icon).flatMap { made in
            image(made.colours, dark: false).flatMap { light in
                image(made.colours, dark: true).map { Rim(light: light, dark: $0) }
            }
        }
        rims.setObject(Box(rim, more: more), forKey: icon)
        return rim
    }

    /// How many icons were measured: once each, for the tests.
    private(set) static var measured = 0

    private final class Box {
        let rim: Rim?
        let more: Bool
        init(_ rim: Rim?, more: Bool) { self.rim = rim; self.more = more }
    }

    /// Let go with the icon: a site that swaps its icon gets a new one.
    private static let rims = NSMapTable<NSImage, Box>.weakToStrongObjects()

    // MARK: - measuring

    /// The side the icon is drawn at to be measured: a 32-point square's
    /// icon on a Retina screen and then some, so a thin stroke at its edge
    /// is still there.
    static let drawn = 64
    /// The side of the stretched icon: plenty for a blur that runs over an
    /// eighth of the square, and scaled smoothly up to it.
    static let grid = 16
    /// How far the blur runs, in cells of the grid.
    static let spread = 2.0

    /// What was measured of an icon: the part of it that is there, as a
    /// share of its square, and its colours stretched over the grid and
    /// blurred, row by row from the top.
    struct Measure {
        let box: CGRect
        let colours: [OKLab]
    }

    static func measure(_ icon: NSImage) -> Measure? {
        measured += 1
        let side = drawn
        var pixels = [UInt8](repeating: 0, count: side * side * 4)
        let made: Bool = pixels.withUnsafeMutableBytes { raw in
            guard let space = CGColorSpace(name: CGColorSpace.sRGB),
                  let context = CGContext(data: raw.baseAddress, width: side, height: side, bitsPerComponent: 8,
                                          bytesPerRow: side * 4, space: space,
                                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
            icon.draw(in: NSRect(x: 0, y: 0, width: side, height: side))
            NSGraphicsContext.restoreGraphicsState()
            return true
        }
        guard made, let box = trim(pixels, side: side) else { return nil }
        let cells = stretch(pixels, side: side, box: box)
        let colours = blur(cells)
        guard colours.count == grid * grid else { return nil }
        let share = CGRect(x: CGFloat(box.minX) / CGFloat(side), y: CGFloat(box.minY) / CGFloat(side),
                           width: CGFloat(box.width) / CGFloat(side), height: CGFloat(box.height) / CGFloat(side))
        return Measure(box: share, colours: colours)
    }

    /// The pixels more there than a tenth: an icon's transparent margins
    /// left off, so its own edge is the square's.
    private static func trim(_ pixels: [UInt8], side: Int) -> CGRect? {
        var minX = side, minY = side, maxX = -1, maxY = -1
        for y in 0..<side {
            for x in 0..<side where pixels[(y * side + x) * 4 + 3] > 25 {
                minX = min(minX, x); maxX = max(maxX, x)
                minY = min(minY, y); maxY = max(maxY, y)
            }
        }
        guard maxX >= minX, maxY >= minY else { return nil }
        return CGRect(x: minX, y: minY, width: maxX - minX + 1, height: maxY - minY + 1)
    }

    /// A cell: red, green and blue already times its alpha, and the alpha.
    private struct Cell {
        var r = 0.0, g = 0.0, b = 0.0, a = 0.0
    }

    /// What is in `box` over the grid, each cell the mean of the pixels
    /// it covers, four by four.
    private static func stretch(_ pixels: [UInt8], side: Int, box: CGRect) -> [Cell] {
        let n = grid, taps = 4
        var cells = [Cell](repeating: Cell(), count: n * n)
        for gy in 0..<n {
            for gx in 0..<n {
                var cell = Cell()
                for ty in 0..<taps {
                    for tx in 0..<taps {
                        let fx = (Double(gx) + (Double(tx) + 0.5) / Double(taps)) / Double(n)
                        let fy = (Double(gy) + (Double(ty) + 0.5) / Double(taps)) / Double(n)
                        let x = min(side - 1, Int(box.minX + fx * box.width))
                        let y = min(side - 1, Int(box.minY + fy * box.height))
                        let at = (y * side + x) * 4
                        cell.r += Double(pixels[at]) / 255
                        cell.g += Double(pixels[at + 1]) / 255
                        cell.b += Double(pixels[at + 2]) / 255
                        cell.a += Double(pixels[at + 3]) / 255
                    }
                }
                let count = Double(taps * taps)
                cells[gy * n + gx] = Cell(r: cell.r / count, g: cell.g / count, b: cell.b / count, a: cell.a / count)
            }
        }
        return cells
    }

    /// The cells blurred, each the mean of the colours near it as much as
    /// they are there: where the icon is clear, the colours of what is
    /// nearest run into it, so a sparkle's points colour the corners too.
    private static func blur(_ cells: [Cell]) -> [OKLab] {
        let n = grid
        let weights = (0..<n).map { d in exp(-Double(d * d) / (2 * spread * spread)) }
        // Across, then down: the blur splits into the two.
        var across = [Cell](repeating: Cell(), count: n * n)
        for y in 0..<n {
            for x in 0..<n {
                var sum = Cell()
                for k in 0..<n {
                    let w = weights[abs(k - x)], c = cells[y * n + k]
                    sum.r += w * c.r; sum.g += w * c.g; sum.b += w * c.b; sum.a += w * c.a
                }
                across[y * n + x] = sum
            }
        }
        var out: [OKLab] = []
        out.reserveCapacity(n * n)
        for y in 0..<n {
            for x in 0..<n {
                var sum = Cell()
                for k in 0..<n {
                    let w = weights[abs(k - y)], c = across[k * n + x]
                    sum.r += w * c.r; sum.g += w * c.g; sum.b += w * c.b; sum.a += w * c.a
                }
                guard sum.a > 1e-6 else { return [] }
                out.append(OKLab(r: min(1, sum.r / sum.a), g: min(1, sum.g / sum.a), b: min(1, sum.b / sum.a)))
            }
        }
        return out
    }

    // MARK: - holding it to the window

    /// The grey edge, Palette.faint, as lightness: an icon's colour is held
    /// no lighter than it in a light window and no darker in a dark one,
    /// so the edge reads on the solid square however pale or black the
    /// icon's own rim. A white tile's edge is the grey one.
    static func faint(dark: Bool) -> Double {
        let faint = Contrast.more ? faintMore : faintPlain
        return dark ? faint.dark : faint.light
    }

    /// Each worked out the first time it is asked for, and so under its own
    /// setting: `faint` asks for the one that holds.
    private static let faintPlain = bothFaints()
    private static let faintMore = bothFaints()

    private static func bothFaints() -> (light: Double, dark: Double) {
        (lightness(of: Palette.NS.faint, dark: false), lightness(of: Palette.NS.faint, dark: true))
    }

    private static func lightness(of colour: NSColor, dark: Bool) -> Double {
        var found = OKLab(L: dark ? 0.44 : 0.87, a: 0, b: 0)
        NSAppearance(named: dark ? .darkAqua : .aqua)?.performAsCurrentDrawingAppearance {
            if let c = colour.usingColorSpace(.sRGB) {
                found = OKLab(r: Double(c.redComponent), g: Double(c.greenComponent), b: Double(c.blueComponent))
            }
        }
        return found.L
    }

    static func held(_ colour: OKLab, dark: Bool) -> OKLab {
        let bound = faint(dark: dark)
        let lightness = dark ? max(colour.L, bound) : min(colour.L, bound)
        return OKLab(L: lightness, a: colour.a, b: colour.b)
    }

    private static func image(_ colours: [OKLab], dark: Bool) -> CGImage? {
        let n = grid
        var bytes = [UInt8](repeating: 255, count: n * n * 4)
        for (at, colour) in colours.enumerated() {
            let (r, g, b) = held(colour, dark: dark).srgb
            bytes[at * 4] = UInt8((r * 255).rounded())
            bytes[at * 4 + 1] = UInt8((g * 255).rounded())
            bytes[at * 4 + 2] = UInt8((b * 255).rounded())
        }
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let provider = CGDataProvider(data: Data(bytes) as CFData) else { return nil }
        return CGImage(width: n, height: n, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: n * 4, space: space,
                       bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue),
                       provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
    }
}

/// The live square's edge with Pinned squares in colour on: the icon's rim,
/// or the grey one.
struct PinRim: View {
    @Environment(\.colorScheme) private var scheme
    /// The rim is a picture: read so that a change of it draws this again.
    @Environment(\.colorSchemeContrast) private var contrast
    let icon: NSImage?
    let radius: CGFloat

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        let _ = contrast
        if let rim = PinColour.rim(for: icon) {
            Image(decorative: scheme == .dark ? rim.dark : rim.light, scale: 1)
                .resizable()
                .interpolation(.medium)
                .mask(shape.strokeBorder(lineWidth: PinColour.width))
                .allowsHitTesting(false)
        } else {
            shape.strokeBorder(Palette.faint, lineWidth: PinColour.width)
                .allowsHitTesting(false)
        }
    }
}
