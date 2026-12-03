import CoreGraphics
import CoreImage
import CoreText
import Foundation

/// A square bitmap drawn in the gallery's 1024-unit, y-down space, with
/// what its SVG drawings need that Core Graphics doesn't have as such:
/// layers that are blurred or offset as a whole (SVG's filters), stroke
/// paints, tiled patterns, and noise worked out pixel by pixel.
final class Sketch {
    let ctx: CGContext
    let pixels: Int
    /// Pixels to a unit.
    let scale: CGFloat
    /// The l alone, at 32 points and below.
    let small: Bool
    /// From the icon's units to the bitmap's pixels.
    private let units: CGAffineTransform

    static let space = CGColorSpace(name: CGColorSpace.sRGB)!

    init?(pixels: Int, small: Bool) {
        guard pixels > 0,
              let ctx = CGContext(data: nil, width: pixels, height: pixels, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: Self.space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { return nil }
        self.ctx = ctx
        self.pixels = pixels
        self.small = small
        scale = CGFloat(pixels) / 1024
        units = CGAffineTransform(translationX: 0, y: CGFloat(pixels)).scaledBy(x: scale, y: -scale)
        ctx.concatenate(units)
        ctx.interpolationQuality = .high
        ctx.setShouldAntialias(true)
    }

    func image() -> CGImage? { ctx.makeImage() }

    // MARK: - layers

    /// Something drawn on a sheet of its own, the size of this one, to be
    /// blurred or laid down as a whole.
    func layer(_ draw: (Sketch) -> Void) -> CGImage? {
        guard let sheet = Sketch(pixels: pixels, small: small) else { return nil }
        draw(sheet)
        return sheet.image()
    }

    /// A layer laid down at `dx`, `dy` units off, inside `clip` when given.
    func put(_ image: CGImage?, dx: CGFloat = 0, dy: CGFloat = 0, alpha: CGFloat = 1,
             blend: CGBlendMode = .normal, clip: CGPath? = nil) {
        guard let image else { return }
        ctx.saveGState()
        if let clip { ctx.addPath(clip); ctx.clip() }
        ctx.concatenate(units.inverted())
        ctx.setAlpha(alpha)
        ctx.setBlendMode(blend)
        ctx.draw(image, in: CGRect(x: dx * scale, y: -dy * scale, width: CGFloat(pixels), height: CGFloat(pixels)))
        ctx.restoreGState()
    }

    /// One context for every blur: making one is the dear part.
    private static let context = CIContext(options: [.cacheIntermediates: false])

    /// The layer under a Gaussian blur of `deviation` units, mixed in
    /// linear light as an SVG filter mixes by default.
    func blurred(_ image: CGImage?, _ deviation: CGFloat) -> CGImage? {
        guard let image else { return nil }
        let sigma = Double(deviation * scale)
        guard sigma > 0.05 else { return image }
        let blurred = CIImage(cgImage: image).applyingGaussianBlur(sigma: sigma)
        return Self.context.createCGImage(blurred, from: CGRect(x: 0, y: 0, width: pixels, height: pixels),
                                          format: .RGBA8, colorSpace: Self.space)
    }

    // MARK: - paint

    static func colour(_ hex: String, _ alpha: CGFloat = 1) -> CGColor {
        var text = hex
        if text.hasPrefix("#") { text.removeFirst() }
        let value = UInt32(text, radix: 16) ?? 0
        return CGColor(colorSpace: space, components: [CGFloat((value >> 16) & 0xFF) / 255, CGFloat((value >> 8) & 0xFF) / 255,
                                                       CGFloat(value & 0xFF) / 255, alpha])!
    }

    static func gradient(_ stops: [(CGFloat, CGColor)]) -> CGGradient {
        CGGradient(colorsSpace: space, colors: stops.map(\.1) as CFArray, locations: stops.map(\.0))!
    }

    /// A linear gradient between two points, padded past both ends as SVG's is.
    func linear(_ stops: [(CGFloat, CGColor)], from: CGPoint, to: CGPoint) {
        ctx.drawLinearGradient(Self.gradient(stops), start: from, end: to,
                               options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
    }

    /// A radial gradient in `box`'s own units (SVG's objectBoundingBox):
    /// round in a square box, an ellipse in any other.
    func radial(_ stops: [(CGFloat, CGColor)], in box: CGRect, cx: CGFloat = 0.5, cy: CGFloat = 0.5, r: CGFloat = 0.5) {
        ctx.saveGState()
        ctx.translateBy(x: box.minX, y: box.minY)
        ctx.scaleBy(x: box.width, y: box.height)
        ctx.drawRadialGradient(Self.gradient(stops), startCenter: CGPoint(x: cx, y: cy), startRadius: 0,
                               endCenter: CGPoint(x: cx, y: cy), endRadius: r, options: [.drawsAfterEndLocation])
        ctx.restoreGState()
    }

    /// Fills inside `path` with whatever `paint` draws.
    func fill(_ path: CGPath, evenOdd: Bool = false, _ paint: () -> Void) {
        ctx.saveGState()
        ctx.addPath(path)
        ctx.clip(using: evenOdd ? .evenOdd : .winding)
        paint()
        ctx.restoreGState()
    }

    func fill(_ path: CGPath, _ colour: CGColor) {
        ctx.addPath(path)
        ctx.setFillColor(colour)
        ctx.fillPath()
    }

    // MARK: - the plate

    static let plate = CGPath(roundedRect: Wordmark.plate, cornerWidth: Wordmark.corner, cornerHeight: Wordmark.corner, transform: nil)

    func plate(_ colour: CGColor) { fill(Self.plate, colour) }

    /// The plate under a vertical gradient, top to bottom, as the gallery's
    /// default.
    func plate(_ stops: [(CGFloat, CGColor)], from: CGPoint = CGPoint(x: 512, y: 100), to: CGPoint = CGPoint(x: 512, y: 924)) {
        fill(Self.plate) { linear(stops, from: from, to: to) }
    }

    /// Inside the plate, whatever `draw` does.
    func onPlate(_ draw: () -> Void) { fill(Self.plate, draw) }

    // MARK: - the mark

    /// The wordmark as the gallery's `mark()` strokes it: the pen scaled
    /// by `k` and widened by `dw` (in the l's own proportion when small),
    /// moved by `dx`, `dy`.
    struct Stroke {
        var k: CGFloat = 1
        var dw: CGFloat = 0
        var dx: CGFloat = 0
        var dy: CGFloat = 0
        var cap: CGLineCap = .round
        var dash: [CGFloat] = []
        /// Always the l, whatever the size (Bare l).
        var l = false
    }

    func line(_ s: Stroke) -> (path: CGPath, width: CGFloat) {
        let small = self.small || s.l
        let ratio = Wordmark.lPen / Wordmark.wordPen
        let width = Wordmark.pen(small: small) * s.k + s.dw * (small ? ratio : 1)
        var move = CGAffineTransform(translationX: s.dx, y: s.dy)
        return (Wordmark.line(small: small).copy(using: &move)!, width)
    }

    /// The stroke's outline, to clip to or test against.
    func outline(_ s: Stroke) -> CGPath {
        let (path, width) = line(s)
        let dashed = s.dash.isEmpty ? path : path.copy(dashingWithPhase: 0, lengths: s.dash)
        return dashed.copy(strokingWithWidth: max(width, 0.01), lineCap: s.cap, lineJoin: .round, miterLimit: 10)
    }

    /// The mark in one colour, the whole stroke at once so where it
    /// crosses itself is no darker.
    func mark(_ colour: CGColor, _ s: Stroke = Stroke()) {
        let (path, width) = line(s)
        guard width > 0 else { return }
        ctx.saveGState()
        ctx.addPath(path)
        ctx.setLineWidth(width)
        ctx.setLineCap(s.cap)
        ctx.setLineJoin(.round)
        if !s.dash.isEmpty { ctx.setLineDash(phase: 0, lengths: s.dash) }
        ctx.setStrokeColor(colour)
        ctx.strokePath()
        ctx.restoreGState()
    }

    /// The mark filled with whatever `paint` draws: a gradient, stripes.
    func mark(_ s: Stroke = Stroke(), paint: () -> Void) {
        fill(outline(s), paint)
    }

    /// SVG's inner shadow (the gallery's `inner`): inside the stroke, the
    /// edge above it shadowed down by `dy`, blurred by `deviation`.
    func innerShadow(_ s: Stroke, dy: CGFloat, deviation: CGFloat, colour: CGColor) {
        let shape = outline(s)
        // Everything but the stroke: the sheet filled, then the stroke
        // cleared out of it. Not an even-odd fill, which would leave colour
        // where the u and the n cross their own stems.
        let around = layer { sheet in
            sheet.ctx.setFillColor(colour)
            sheet.ctx.fill(CGRect(x: 0, y: 0, width: 1024, height: 1024))
            sheet.ctx.setBlendMode(.clear)
            sheet.fill(shape, colour)
        }
        put(blurred(around, deviation), dy: dy, clip: shape)
    }

    // MARK: - patterns

    /// SVG's pattern: one tile drawn again and again from `origin`, each
    /// clipped to itself as a pattern tile is, over `area`.
    func tiles(origin: CGPoint, size: CGSize, over area: CGRect, _ draw: (CGContext) -> Void) {
        let firstX = floor((area.minX - origin.x) / size.width), lastX = ceil((area.maxX - origin.x) / size.width)
        let firstY = floor((area.minY - origin.y) / size.height), lastY = ceil((area.maxY - origin.y) / size.height)
        var row = firstY
        while row < lastY {
            var column = firstX
            while column < lastX {
                ctx.saveGState()
                ctx.translateBy(x: origin.x + column * size.width, y: origin.y + row * size.height)
                ctx.clip(to: CGRect(origin: .zero, size: size))
                draw(ctx)
                ctx.restoreGState()
                column += 1
            }
            row += 1
        }
    }

    // MARK: - text

    /// SVG's text: `string` with its baseline's left end at `at`.
    func text(_ string: String, at: CGPoint, size: CGFloat, colour: CGColor) {
        let font = CTFontCreateUIFontForLanguage(.userFixedPitch, size, nil)
            ?? CTFontCreateWithName("Menlo" as CFString, size, nil)
        let attributes: [CFString: Any] = [kCTFontAttributeName: font, kCTForegroundColorAttributeName: colour]
        let line = CTLineCreateWithAttributedString(CFAttributedStringCreate(nil, string as CFString, attributes as CFDictionary))
        ctx.saveGState()
        ctx.textMatrix = CGAffineTransform(scaleX: 1, y: -1)
        ctx.textPosition = at
        CTLineDraw(line, ctx)
        ctx.restoreGState()
    }

    // MARK: - noise

    /// The bitmap's pixels as premultiplied RGBA bytes, row 0 at the top,
    /// read from `image` or blank.
    struct Pixels {
        let side: Int
        var bytes: [UInt8]

        init(side: Int) {
            self.side = side
            bytes = [UInt8](repeating: 0, count: side * side * 4)
        }

        init?(_ image: CGImage?, side: Int) {
            guard let image else { return nil }
            self.init(side: side)
            let drawn = bytes.withUnsafeMutableBytes { raw -> Bool in
                guard let ctx = CGContext(data: raw.baseAddress, width: side, height: side, bitsPerComponent: 8, bytesPerRow: side * 4,
                                          space: Sketch.space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
                else { return false }
                ctx.draw(image, in: CGRect(x: 0, y: 0, width: side, height: side))
                return true
            }
            guard drawn else { return nil }
        }

        func image() -> CGImage? {
            let data = Data(bytes) as CFData
            guard let provider = CGDataProvider(data: data) else { return nil }
            return CGImage(width: side, height: side, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: side * 4, space: Sketch.space,
                           bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
                           provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent)
        }
    }

    /// The pixels inside the plate, each with the point of icon space it
    /// stands for: what a browser works a filter out at.
    private func plated(_ each: (_ index: Int, _ x: Double, _ y: Double) -> Void) {
        let low = max(0, Int((Wordmark.plate.minX * scale).rounded(.down)))
        let high = min(pixels, Int((Wordmark.plate.maxX * scale).rounded(.up)))
        for row in low..<max(low, high) {
            for column in low..<max(low, high) {
                each((row * pixels + column) * 4, Double(column) / Double(scale), Double(row) / Double(scale))
            }
        }
    }

    /// The gallery's grain: fractal noise turned by a colour matrix into
    /// specks of one colour, alpha = a × noise + b.
    func grain(frequency: Double, seed: Int, rgb: (Double, Double, Double), a: Double, b: Double,
               frequencyY: Double? = nil) -> CGImage? {
        let noise = Turbulence(seed: seed, baseX: frequency, baseY: frequencyY ?? frequency, octaves: 2)
        // An SVG filter works in linear light: the matrix's colour is a
        // linear one, and comes out lighter once turned back into sRGB.
        let colour = (Self.srgb(rgb.0), Self.srgb(rgb.1), Self.srgb(rgb.2))
        var out = Pixels(side: pixels)
        plated { index, x, y in
            let alpha = min(max(a * noise.value(3, x: x, y: y) + b, 0), 1)
            out.bytes[index] = UInt8((colour.0 * alpha * 255).rounded())
            out.bytes[index + 1] = UInt8((colour.1 * alpha * 255).rounded())
            out.bytes[index + 2] = UInt8((colour.2 * alpha * 255).rounded())
            out.bytes[index + 3] = UInt8((alpha * 255).rounded())
        }
        return out.image()
    }

    /// A linear-light channel in sRGB's curve.
    static func srgb(_ linear: Double) -> Double {
        linear <= 0.003_130_8 ? 12.92 * linear : 1.055 * pow(linear, 1 / 2.4) - 0.055
    }

    /// Kritt's chalk: the layer pushed about by noise (feDisplacementMap,
    /// `amount` units), then kept only where a second reading of the
    /// noise allows (alpha = 3.2 × noise − 0.9).
    func chalk(_ image: CGImage?, amount: Double, frequency: Double, seed: Int) -> CGImage? {
        guard let source = Pixels(image, side: pixels) else { return nil }
        let noise = Turbulence(seed: seed, baseX: frequency, baseY: frequency, octaves: 2)
        var out = Pixels(side: pixels)
        let push = amount * Double(scale)
        plated { index, x, y in
            let column = index / 4 % pixels, row = index / 4 / pixels
            let fromX = Int((Double(column) + push * (noise.value(0, x: x, y: y) - 0.5)).rounded())
            let fromY = Int((Double(row) + push * (noise.value(1, x: x, y: y) - 0.5)).rounded())
            guard fromX >= 0, fromX < pixels, fromY >= 0, fromY < pixels else { return }
            let keep = min(max(3.2 * noise.value(3, x: x, y: y) - 0.9, 0), 1)
            let from = (fromY * pixels + fromX) * 4
            for channel in 0..<4 {
                out.bytes[index + channel] = UInt8((Double(source.bytes[from + channel]) * keep).rounded())
            }
        }
        return out.image()
    }
}
