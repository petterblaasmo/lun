import CoreGraphics
import Foundation

// Each icon as the gallery draws it (Icon/alternates/gallery.html, ICONS),
// the SVG's colours, layers and filters taken across one for one. Where a
// number looks arbitrary it is the gallery's.

private func c(_ hex: String, _ alpha: CGFloat = 1) -> CGColor { Sketch.colour(hex, alpha) }
private typealias Stroke = Sketch.Stroke

/// The gallery's seeded random numbers (mulberry32), so the stars, the
/// snow and the bark fall where they do there.
private struct Seeded {
    var seed: Int32
    mutating func next() -> CGFloat {
        seed = seed &+ 0x6D2B_79F5
        let s = seed
        var t = Int32(bitPattern: UInt32(bitPattern: s ^ Int32(bitPattern: UInt32(bitPattern: s) >> 15))) &* (1 | s)
        t = (t &+ ((t ^ Int32(bitPattern: UInt32(bitPattern: t) >> 7)) &* (61 | t))) ^ t
        return CGFloat(Double(UInt32(bitPattern: t ^ Int32(bitPattern: UInt32(bitPattern: t) >> 14))) / 4_294_967_296)
    }
}

/// Where the word lies, roughly: what the stars, the snow and the bark keep out of.
private func inMark(_ x: CGFloat, _ y: CGFloat) -> Bool { x > 200 && x < 830 && y > 335 && y < 690 }

private extension Sketch {
    /// A filled ellipse, turned `degrees` about its centre as SVG's rotate does.
    func ellipse(_ cx: CGFloat, _ cy: CGFloat, _ rx: CGFloat, _ ry: CGFloat, _ colour: CGColor, turned degrees: CGFloat = 0) {
        ctx.saveGState()
        ctx.translateBy(x: cx, y: cy)
        ctx.rotate(by: degrees * .pi / 180)
        ctx.setFillColor(colour)
        ctx.fillEllipse(in: CGRect(x: -rx, y: -ry, width: 2 * rx, height: 2 * ry))
        ctx.restoreGState()
    }

    func circle(_ cx: CGFloat, _ cy: CGFloat, _ r: CGFloat, _ colour: CGColor) {
        ellipse(cx, cy, r, r, colour)
    }

    /// The mark with a glow under it (SVG's blur merged under the source).
    func glowing(_ colour: CGColor, deviation: CGFloat, times: Int = 1, _ s: Stroke = Stroke()) {
        let glow = blurred(layer { $0.mark(colour, s) }, deviation)
        for _ in 0..<times { put(glow) }
        mark(colour, s)
    }

    /// The gallery's `sq`: a cell as a square, inset by `pad`; with no
    /// inset a hair larger, so neighbours meet without seams.
    func square(_ cell: PixelGrid.Cell, pad: CGFloat = 0, dx: CGFloat = 0, dy: CGFloat = 0) -> CGRect {
        let side = pad > 0 ? cell.side - 2 * pad : cell.side + 0.5
        return CGRect(x: cell.x + pad + dx, y: cell.y + pad + dy, width: side, height: side)
    }

    func fill(_ rect: CGRect, _ colour: CGColor) {
        ctx.setFillColor(colour)
        ctx.fill(rect)
    }

    /// A line of `width` from `a` to `b`.
    func stroke(_ path: CGPath, _ colour: CGColor, width: CGFloat, cap: CGLineCap = .butt, dash: [CGFloat] = []) {
        ctx.saveGState()
        ctx.addPath(path)
        ctx.setLineWidth(width)
        ctx.setLineCap(cap)
        ctx.setLineJoin(.round)
        if !dash.isEmpty { ctx.setLineDash(phase: 0, lengths: dash) }
        ctx.setStrokeColor(colour)
        ctx.strokePath()
        ctx.restoreGState()
    }

    /// The gallery's grain laid over the plate.
    func grained(_ frequency: Double, rgb: (Double, Double, Double), a: Double, b: Double, opacity: CGFloat,
                 seed: Int = 4, frequencyY: Double? = nil) {
        put(grain(frequency: frequency, seed: seed, rgb: rgb, a: a, b: b, frequencyY: frequencyY), alpha: opacity, clip: Sketch.plate)
    }
}

extension AppIcon {
    /// Draws the icon on `s`, the whole word or (small) the l alone.
    /// `wash` is Romfarge's space colours; the others take no notice of it.
    func draw(on s: Sketch, wash: IconWash?) {
        let small = s.small
        switch self {
        // MARK: Colours
        case .papir:
            s.plate(c("F4EEE6")); s.mark(c("171717"))
        case .blekk:
            s.plate(c("171717")); s.mark(c("F4EEE6"))
        case .fjord:
            s.plate([(0, c("2B527C")), (1, c("16304D"))]); s.mark(c("E9F0F6"))
        case .mose:
            s.plate(c("3F5B3B")); s.mark(c("EDE6D3"))
        case .tytte:
            s.plate(c("B4233A")); s.mark(c("FFF4F0"))
        case .multe:
            s.plate(c("F3A33C")); s.mark(c("2A1A08"))
        case .lyng:
            s.plate(c("7A5C9E")); s.mark(c("F5EEFF"))
        case .sno:
            s.plate([(0, c("FFFFFF")), (1, c("E4EAF0"))]); s.mark(c("4F5F70"))
        case .kanari:
            s.plate(c("FFCC33")); s.mark(c("171717"))

        // MARK: Themes
        case .nordlys:
            s.plate(c("0A1324"))
            let bands = s.layer { t in
                t.ellipse(330, 290, 340, 105, c("35E0A1", 0.9), turned: -18)
                t.ellipse(640, 390, 330, 85, c("22A9D6", 0.8), turned: -10)
                t.ellipse(740, 230, 220, 85, c("8B5CF6", 0.75))
                t.ellipse(300, 820, 300, 70, c("1BB38A", 0.35))
            }
            s.put(s.blurred(bands, 64), clip: Sketch.plate)
            s.glowing(c("F2FFF9"), deviation: 10)
        case .midnattssol:
            s.plate([(0, c("FFD580")), (0.5, c("FF9A76")), (1, c("C9579A"))]); s.mark(c("2A1530"))
        case .morketid:
            s.onPlate { s.radial([(0, c("2D3474")), (1, c("0B0D22"))], in: Wordmark.plate, cy: 0.15, r: 1) }
            var r = Seeded(seed: 11)
            s.onPlate {
                for _ in 0..<60 {
                    let x = 130 + r.next() * 764, y = 130 + r.next() * 764, size = 0.8 + r.next() * 2.6, o = 0.3 + r.next() * 0.65
                    if inMark(x, y) && r.next() > 0.25 { continue }
                    s.circle(x, y, size * 1.5, c("FFFFFF", o))
                }
            }
            if !small {
                // A thin moon: one disc with another taken out of it.
                let cut = CGMutablePath()
                cut.addRect(CGRect(x: 0, y: 0, width: 1024, height: 1024))
                cut.addEllipse(in: CGRect(x: 798 - 46, y: 220 - 46, width: 92, height: 92))
                s.fill(cut, evenOdd: true) { s.circle(776, 236, 50, c("F6E7B0")) }
            }
            s.mark(c("F6E7B0"))
        case .romfarge:
            let wash = wash ?? .unset
            if wash.stops.count == 1, let only = wash.stops.first {
                s.plate(CGColor(colorSpace: Sketch.space, components: [only.r, only.g, only.b, 1])!)
            } else {
                // Along the space's own angle, over the plate as CSS lays
                // a gradient over a box: its corners on the line's ends.
                let turn = wash.angle * .pi / 180
                let dx = sin(turn), dy = -cos(turn)
                let box = Wordmark.plate
                let length = abs(box.width * dx) + abs(box.height * dy)
                let from = CGPoint(x: box.midX - dx * length / 2, y: box.midY - dy * length / 2)
                let to = CGPoint(x: box.midX + dx * length / 2, y: box.midY + dy * length / 2)
                let last = CGFloat(max(wash.stops.count - 1, 1))
                let stops = wash.stops.enumerated().map { (CGFloat($0.offset) / last, CGColor(colorSpace: Sketch.space, components: [$0.element.r, $0.element.g, $0.element.b, 1])!) }
                s.onPlate { s.linear(stops, from: from, to: to) }
            }
            s.grained(0.85, rgb: (0, 0, 0), a: 1.2, b: -0.52, opacity: 0.35)
            s.mark(c("171717"))
        case .riso:
            s.plate(c("F2EEE4"))
            s.grained(0.9, rgb: (0.2, 0.15, 0.1), a: 1.4, b: -0.55, opacity: 0.55)
            // The two inks are one layer printed over the paper: pink lies
            // on blue inside it, and the layer as a whole multiplies.
            let inks = s.layer { t in
                t.mark(c("2F7FD1"), Stroke(dx: 9, dy: 7))
                t.mark(c("FF5FA2"), Stroke(dx: -9, dy: -6))
            }
            s.put(inks, blend: .multiply)
        case .jul:
            s.plate(c("1E4A35"))
            var r = Seeded(seed: 3)
            s.onPlate {
                for _ in 0..<34 {
                    let x = 130 + r.next() * 764, y = 130 + r.next() * 764
                    if inMark(x, y) { continue }
                    s.circle(x, y, 3 + r.next() * 6, c("FFFFFF", 0.35 + r.next() * 0.5))
                }
            }
            // Candy stripes: 24 red in every 56, turned 40°.
            s.mark {
                s.fill(CGRect(x: 0, y: 0, width: 1024, height: 1024), c("FFFDF8"))
                s.ctx.rotate(by: 40 * .pi / 180)
                for band in -40...40 {
                    s.fill(CGRect(x: CGFloat(band) * 56, y: -3000, width: 24, height: 6000), c("D7263D"))
                }
            }
        case .regnbue:
            s.plate(c("171717"))
            let flag: [(CGFloat, CGColor)] = [(0, c("E40303")), (0.2, c("FF8C00")), (0.4, c("FFED00")),
                                              (0.6, c("008026")), (0.8, c("24408E")), (1, c("732982"))]
            s.mark {
                if small {
                    s.linear(flag, from: CGPoint(x: 0, y: 232), to: CGPoint(x: 0, y: 792))
                } else {
                    s.linear(flag, from: CGPoint(x: 217, y: 0), to: CGPoint(x: 807, y: 0))
                }
            }

        // MARK: Materials
        case .glass:
            s.plate([(0, c("7FA7FF")), (1, c("FF9EC4"))], from: CGPoint(x: 100, y: 100), to: CGPoint(x: 924, y: 924))
            let blobs = s.layer { t in
                t.circle(260, 250, 230, c("FFD36E"))
                t.circle(820, 800, 260, c("6EE7FF"))
                t.circle(780, 230, 150, c("B48CFF"))
            }
            s.put(s.blurred(blobs, 70), clip: Sketch.plate)
            s.onPlate {
                s.fill(CGRect(x: 0, y: 0, width: 1024, height: 1024), c("FFFFFF", 0.26))
                s.linear([(0, c("FFFFFF", 0.6)), (0.45, c("FFFFFF", 0))], from: .zero, to: CGPoint(x: 0, y: 1024))
            }
            s.stroke(CGPath(roundedRect: CGRect(x: 103, y: 103, width: 818, height: 818), cornerWidth: 181, cornerHeight: 181, transform: nil),
                     c("FFFFFF", 0.75), width: 6)
            let shadow = s.blurred(s.layer { $0.mark(c("1B2A5A")) }, 10)
            s.put(shadow, dy: 8, alpha: 0.28 * 0.95)
            s.mark(c("FFFFFF", 0.95))
        case .alu:
            s.plate([(0, c("E6E9ED")), (0.5, c("B7BCC3")), (1, c("D9DCE1"))], from: CGPoint(x: 100, y: 100), to: CGPoint(x: 924, y: 924))
            // Brushed: noise stretched sideways until it is streaks.
            s.grained(0.002, rgb: (0.2, 0.22, 0.25), a: 1.4, b: -0.5, opacity: 0.45, seed: 9, frequencyY: 0.55)
            s.mark(c("FFFFFF", 0.75), Stroke(dy: 4))
            s.mark(c("9097A0"))
            s.innerShadow(Stroke(), dy: 7, deviation: 4, colour: c("000000", 0.55))
        case .keramikk:
            s.onPlate { s.radial([(0, c("D3E8DA")), (0.55, c("8DB79E")), (1, c("5B876F"))], in: Wordmark.plate, cx: 0.35, cy: 0.28, r: 0.95) }
            let shine = s.layer { $0.ellipse(360, 240, 220, 80, c("FFFFFF"), turned: -18) }
            s.put(s.blurred(shine, 28), alpha: 0.5, clip: Sketch.plate)
            s.mark(c("23392D", 0.9))
            s.mark(c("FFFFFF", 0.28), Stroke(k: 0.22, dx: -6, dy: -8))
        case .strikk:
            s.plate(c("B8342E"))
            // One stitch: a V of two thick strands, each with a lighter thread on it.
            s.onPlate {
                s.tiles(origin: .zero, size: CGSize(width: 36, height: 40), over: Wordmark.plate) { ctx in
                    func strand(_ from: CGPoint, _ control: CGPoint, _ to: CGPoint, _ colour: CGColor, _ width: CGFloat) {
                        ctx.move(to: from)
                        ctx.addQuadCurve(to: to, control: control)
                        ctx.setLineWidth(width)
                        ctx.setLineCap(.round)
                        ctx.setStrokeColor(colour)
                        ctx.strokePath()
                    }
                    strand(CGPoint(x: 4, y: 2), CGPoint(x: 8, y: 22), CGPoint(x: 18, y: 36), c("9A2823"), 10)
                    strand(CGPoint(x: 32, y: 2), CGPoint(x: 28, y: 22), CGPoint(x: 18, y: 36), c("9A2823"), 10)
                    strand(CGPoint(x: 6, y: 4), CGPoint(x: 9, y: 18), CGPoint(x: 16, y: 30), c("D45048"), 3)
                    strand(CGPoint(x: 30, y: 4), CGPoint(x: 27, y: 18), CGPoint(x: 20, y: 30), c("D45048"), 3)
                }
            }
            s.mark(c("F3E6CF"))
            s.mark(c("D6C29E"), Stroke(k: 0.5, cap: .butt, dash: [14, 12]))
        case .bjork:
            s.plate([(0, c("F6F3EC")), (1, c("E4DED2"))], from: CGPoint(x: 100, y: 512), to: CGPoint(x: 924, y: 512))
            var r = Seeded(seed: 5)
            var bark: [(CGRect, CGFloat)] = []
            for _ in 0..<40 {
                let w = 30 + r.next() * 120, h = 7 + r.next() * 11, x = 110 + r.next() * (800 - w), y = 120 + r.next() * 780
                if inMark(x, y) || inMark(x + w, y) { continue }
                bark.append((CGRect(x: x, y: y, width: w, height: h), 0.6 + r.next() * 0.35))
            }
            var lines: [CGFloat] = []
            var y: CGFloat = 140
            while y < 900 { lines.append(y); y += 34 + r.next() * 30 }
            s.onPlate {
                for line in lines { s.fill(CGRect(x: 100, y: line, width: 824, height: 2), c("8C7B6A", 0.12)) }
                for (rect, opacity) in bark {
                    s.fill(CGPath(roundedRect: rect, cornerWidth: rect.height / 2, cornerHeight: rect.height / 2, transform: nil), c("2B2522", opacity))
                }
            }
            s.mark(c("2A2420"))
        case .preget:
            s.plate(c("F4EEE6"))
            s.grained(0.8, rgb: (0.3, 0.25, 0.2), a: 1.2, b: -0.52, opacity: 0.4)
            s.mark(c("FFFFFF", 0.8), Stroke(dy: 3))
            // The l alone pressed deeper than the word: at 16 points the
            // gallery's pale press was all but gone into the paper.
            s.mark(c(small ? "CFC0A8" : "E0D5C4"))
            s.innerShadow(Stroke(), dy: 9, deviation: 6, colour: c("4A3820", small ? 0.8 : 0.6))
        case .neon:
            s.onPlate { s.radial([(0, c("2D1733")), (1, c("0E0A12"))], in: Wordmark.plate, r: 0.75) }
            s.put(s.blurred(s.layer { $0.mark(c("FF2E88", 0.85), Stroke(k: 1.4)) }, 20))
            s.put(s.blurred(s.layer { $0.mark(c("FF5AA5"), Stroke(k: 0.75)) }, 5))
            s.mark(c("FFE6F2"), Stroke(k: 0.32))
        case .gull:
            s.plate([(0, c("1C1C1C")), (1, c("0A0A0A"))])
            let foil: [(CGFloat, CGColor)] = [(0, c("7A5A22")), (0.3, c("F7E7A6")), (0.55, c("B8892F")), (0.78, c("FFF1BE")), (1, c("8C6A2A"))]
            s.mark {
                if small {
                    s.linear(foil, from: CGPoint(x: 440, y: 230), to: CGPoint(x: 590, y: 790))
                } else {
                    s.linear(foil, from: CGPoint(x: 210, y: 320), to: CGPoint(x: 814, y: 700))
                }
            }
        case .emalje:
            s.plate(c("1C2B4D"))
            s.mark(Stroke(dw: 26)) {
                s.linear([(0, c("B8892F")), (0.5, c("F7E3A0")), (1, c("A97C2A"))], from: CGPoint(x: 210, y: 300), to: CGPoint(x: 814, y: 724))
            }
            s.mark(c("F25C4A"), Stroke(dw: -6))
            s.mark(c("FFFFFF", 0.35), Stroke(k: 0.2, dx: -7, dy: -9))
        case .kritt:
            s.plate(c("2E4A3D"))
            let smudges = s.layer { t in
                t.ellipse(380, 700, 300, 90, c("FFFFFF", 0.08))
                t.ellipse(700, 260, 220, 70, c("FFFFFF", 0.06))
            }
            s.put(s.blurred(smudges, 40), clip: Sketch.plate)
            s.put(s.chalk(s.layer { $0.mark(c("F1F0E8")) }, amount: 14, frequency: 0.9, seed: 2))

        // MARK: New forms
        case .tegning:
            s.plate(c("1F4F8C"))
            let step = 10 * Wordmark.scale
            // The canvas's own grid, a line along each square's top and left.
            s.onPlate {
                s.tiles(origin: CGPoint(x: Wordmark.originX, y: Wordmark.originY), size: CGSize(width: step, height: step), over: Wordmark.plate) { ctx in
                    let edges = CGMutablePath()
                    edges.addRect(CGRect(x: 0, y: 0, width: step, height: 1))
                    edges.addRect(CGRect(x: 0, y: 0, width: 1, height: step))
                    ctx.addPath(edges)
                    ctx.setFillColor(c("FFFFFF", 0.13))
                    ctx.fillPath()
                }
            }
            if !small {
                let u = Wordmark.uCentre, n = Wordmark.nCentre, pen = Wordmark.wordPen
                let arcs = CGMutablePath()
                for centre in [u, n] {
                    arcs.addEllipse(in: CGRect(x: centre.x - Wordmark.radius, y: centre.y - Wordmark.radius,
                                               width: 2 * Wordmark.radius, height: 2 * Wordmark.radius))
                }
                s.stroke(arcs, c("E8F1FF", 0.55), width: 2, dash: [8, 7])
                let ticks = CGMutablePath()
                for centre in [u, n] {
                    ticks.move(to: CGPoint(x: centre.x, y: centre.y - 14)); ticks.addLine(to: CGPoint(x: centre.x, y: centre.y + 14))
                    ticks.move(to: CGPoint(x: centre.x - 14, y: centre.y)); ticks.addLine(to: CGPoint(x: centre.x + 14, y: centre.y))
                }
                let x = Wordmark.originX
                ticks.move(to: CGPoint(x: x, y: 740)); ticks.addLine(to: CGPoint(x: x + pen, y: 740))
                ticks.move(to: CGPoint(x: x, y: 728)); ticks.addLine(to: CGPoint(x: x, y: 752))
                ticks.move(to: CGPoint(x: x + pen, y: 728)); ticks.addLine(to: CGPoint(x: x + pen, y: 752))
                s.stroke(ticks, c("E8F1FF", 0.7), width: 2)
                s.text("13", at: CGPoint(x: x, y: 790), size: 30, colour: c("E8F1FF", 0.8))
                s.text("r20", at: CGPoint(x: n.x + 24, y: n.y + 40), size: 30, colour: c("E8F1FF", 0.8))
            }
            s.mark(c("E8F1FF"))
            if small {
                // The l alone drawn solid, its centreline dashed in the
                // plate's blue: the outline's rim is half a pixel at 16
                // points, and the l it drew was a faint blue bar.
                s.mark(c("1F4F8C", 0.8), Stroke(k: 0.12, cap: .butt, dash: [14, 11]))
            } else {
                s.mark(c("1F4F8C"), Stroke(dw: -12))
                s.mark(c("E8F1FF", 0.7), Stroke(k: 0, dw: 2.5, cap: .butt, dash: [10, 8]))
            }
        case .barel:
            s.plate(c("F4EEE6")); s.mark(c("171717"), Stroke(l: true))
        case .lys:
            s.onPlate { s.radial([(0, c("5C3418")), (1, c("1C110A"))], in: Wordmark.plate, cy: 0.85, r: 0.9) }
            s.put(s.blurred(s.layer { $0.circle(512, 350, 190, c("FFB84A")) }, 46), alpha: 0.38)
            let body = CGMutablePath()
            body.move(to: CGPoint(x: 512, y: 470)); body.addLine(to: CGPoint(x: 512, y: 760))
            s.fill(body.copy(strokingWithWidth: Wordmark.lPen, lineCap: .round, lineJoin: .round, miterLimit: 10)) {
                s.linear([(0, c("FFF7E4")), (1, c("E6CDA0"))], from: CGPoint(x: 446, y: 0), to: CGPoint(x: 578, y: 0))
            }
            let wick = CGMutablePath()
            wick.move(to: CGPoint(x: 512, y: 420)); wick.addLine(to: CGPoint(x: 512, y: 462))
            s.stroke(wick, c("2A1A0E"), width: 9, cap: .round)
            let flame = CGMutablePath()
            flame.move(to: CGPoint(x: 512, y: 222))
            flame.addCurve(to: CGPoint(x: 512, y: 428), control1: CGPoint(x: 566, y: 300), control2: CGPoint(x: 572, y: 372))
            flame.addCurve(to: CGPoint(x: 512, y: 222), control1: CGPoint(x: 452, y: 372), control2: CGPoint(x: 458, y: 300))
            flame.closeSubpath()
            s.fill(flame) {
                s.radial([(0, c("FFFCE8")), (0.45, c("FFD25A")), (1, c("FF8A1F"))], in: flame.boundingBoxOfPath, cy: 0.72, r: 0.6)
            }

        // MARK: Pixel
        case .piksel:
            s.plate(c("1C1F3A"))
            for cell in PixelGrid.lit(small: small) { s.fill(s.square(cell), c("FFD166")) }
        case .rutepapir:
            let side = PixelGrid.side(small: small)
            s.plate(c("F4EEE6"))
            s.onPlate {
                s.tiles(origin: CGPoint(x: 100, y: 100), size: CGSize(width: side, height: side), over: Wordmark.plate) { ctx in
                    let edges = CGMutablePath()
                    edges.addRect(CGRect(x: 0, y: 0, width: side, height: 0.8))
                    edges.addRect(CGRect(x: 0, y: 0, width: 0.8, height: side))
                    ctx.addPath(edges)
                    ctx.setFillColor(c("8FA9CC", 0.55))
                    ctx.fillPath()
                }
            }
            for cell in PixelGrid.lit(small: small) { s.fill(s.square(cell, pad: 1.6), c("171717")) }
        case .fosfor:
            s.onPlate { s.radial([(0, c("0E2C1B")), (1, c("030A07"))], in: Wordmark.plate, r: 0.75) }
            let lit = s.layer { t in
                for cell in PixelGrid.lit(small: small) { t.fill(t.square(cell, pad: 1.5), c("7CFFA8")) }
            }
            let glow = s.blurred(lit, 12)
            s.put(glow); s.put(glow); s.put(lit)
            // Scanlines: a dark band in every ten.
            s.onPlate {
                s.tiles(origin: .zero, size: CGSize(width: 10, height: 10), over: Wordmark.plate) { ctx in
                    ctx.setFillColor(c("000000", 0.42))
                    ctx.fill(CGRect(x: 0, y: 5, width: 10, height: 4))
                }
            }
        case .lommeregner:
            let cells = PixelGrid.cells(small: small)
            s.plate(c("C5CFB2"))
            for cell in cells where !cell.on { s.fill(s.square(cell, pad: 2.5), c("26321F", 0.07)) }
            for cell in cells where cell.on { s.fill(s.square(cell, pad: 2.5, dx: 5, dy: 5), c("26321F", 0.2)) }
            for cell in cells where cell.on { s.fill(s.square(cell, pad: 2.5), c("26321F")) }
        case .perler:
            let beads = ["E85D5D", "F2A541", "F6D55C", "5FB98A", "4C8DD6", "9A6BD1"]
            let cells = PixelGrid.cells(small: small, side: small ? 824 / 18 : 824 / 26)
            s.plate(c("F6F2EA"))
            for cell in cells where !cell.on {
                s.circle(cell.x + cell.side / 2, cell.y + cell.side / 2, cell.side * 0.09, c("000000", 0.12))
            }
            for cell in cells where cell.on {
                let x = cell.x + cell.side / 2, y = cell.y + cell.side / 2, r = cell.side * 0.49
                let bead = CGPath(ellipseIn: CGRect(x: x - r, y: y - r, width: 2 * r, height: 2 * r), transform: nil)
                s.fill(bead, c(beads[(cell.i + cell.j) % beads.count]))
                s.stroke(bead, c("000000", 0.18), width: 1.5)
                s.circle(x, y, cell.side * 0.16, c("F6F2EA"))
            }
        case .kloss:
            let lit = PixelGrid.lit(small: small), depth: CGFloat = small ? 16 : 11
            s.plate([(0, c("76B6F2")), (1, c("3B7DD8"))])
            for cell in lit {
                s.fill(s.square(cell, dx: depth, dy: depth), c("1E3A6E"))
                s.fill(s.square(cell, dx: depth / 2, dy: depth / 2), c("1E3A6E"))
            }
            for cell in lit { s.fill(s.square(cell), c("FFE45C")) }
            for cell in lit { s.stroke(CGPath(rect: s.square(cell), transform: nil), c("E2C23A"), width: 1.6) }
        case .korssting:
            let side: CGFloat = small ? 824 / 22 : 824 / 34
            s.plate(c("EFE8DA"))
            // The linen's holes: a quarter of a dot in each square's corner,
            // as the gallery's pattern tile cuts its dot.
            s.onPlate {
                s.tiles(origin: CGPoint(x: 100, y: 100), size: CGSize(width: side, height: side), over: Wordmark.plate) { ctx in
                    ctx.setFillColor(c("BFB297", 0.55))
                    ctx.fillEllipse(in: CGRect(x: -side * 0.11, y: -side * 0.11, width: side * 0.22, height: side * 0.22))
                }
            }
            let lit = PixelGrid.lit(small: small, side: side)
            func cross(_ cell: PixelGrid.Cell) -> CGPath {
                let a = cell.side * 0.16, path = CGMutablePath()
                path.move(to: CGPoint(x: cell.x + a, y: cell.y + a)); path.addLine(to: CGPoint(x: cell.x + cell.side - a, y: cell.y + cell.side - a))
                path.move(to: CGPoint(x: cell.x + cell.side - a, y: cell.y + a)); path.addLine(to: CGPoint(x: cell.x + a, y: cell.y + cell.side - a))
                return path
            }
            for cell in lit { s.stroke(cross(cell), c("B8342E"), width: cell.side * 0.3, cap: .round) }
            for cell in lit { s.stroke(cross(cell), c("E06A5F", 0.8), width: cell.side * 0.09, cap: .round) }
        case .kveld:
            let lit = PixelGrid.lit(small: small)
            let low = lit.map(\.y).min() ?? 0, high = lit.map(\.y).max() ?? 0
            s.plate(c("1A1033"))
            for cell in lit {
                s.fill(s.square(cell), Self.sunset((cell.y - low) / max(1, high - low)))
            }
        }
    }

    /// Kveld's colour at t, gold to coral to violet, mixed in sRGB and
    /// rounded to bytes as the gallery's `mix` does.
    static func sunset(_ t: CGFloat) -> CGColor {
        let stops: [[Int]] = [[0xFF, 0xD1, 0x66], [0xFF, 0x7A, 0x6B], [0xB8, 0x5C, 0xF0]]
        let t = min(max(t, 0), 1)
        let segment = min(stops.count - 2, Int(t * CGFloat(stops.count - 1)))
        let u = t * CGFloat(stops.count - 1) - CGFloat(segment)
        let mixed = (0..<3).map { k -> CGFloat in
            let a = CGFloat(stops[segment][k]), b = CGFloat(stops[segment + 1][k])
            return (a + (b - a) * u).rounded() / 255
        }
        return CGColor(colorSpace: Sketch.space, components: mixed + [1])!
    }
}
