import CoreGraphics
import Foundation

/// The wordmark on an icon, in the gallery's own space: 1024 units across,
/// y growing downward as in SVG, the plate 824 square at 100. The same
/// geometry as Icon/icon.swift: a 143 × 77 canvas written with a 13-unit
/// round pen, 71.5% of the plate wide; at 32 points and below the l alone,
/// 16% of the plate wide and 68% tall.
public enum Wordmark {
    public static let canvas = CGSize(width: 143, height: 77)
    public static let pen: CGFloat = 13
    public static let plate = CGRect(x: 100, y: 100, width: 824, height: 824)
    public static let corner: CGFloat = 184

    /// From the canvas to the icon's space.
    static let scale: CGFloat = 824 * 0.715 / 143
    static let originX: CGFloat = 512 - 143 * scale / 2
    static let originY: CGFloat = 512 - 77 * scale / 2
    /// The whole word's pen, and the lone l's.
    public static let wordPen: CGFloat = pen * scale
    public static let lPen: CGFloat = 824 * 0.16
    /// The u's and the n's arcs.
    static let radius: CGFloat = 20 * scale

    /// A point of the canvas in the icon's space.
    static func point(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
        CGPoint(x: originX + x * scale, y: originY + y * scale)
    }

    /// The line the pen follows: l, u, n, in the order a hand writes them.
    public static let word: CGPath = {
        let line = CGMutablePath()
        line.move(to: point(6.5, 6.5))
        line.addLine(to: point(6.5, 70.5))
        line.move(to: point(32.5, 30.5))
        line.addLine(to: point(32.5, 50.5))
        // Under, through the bottom: in a y-down space that is the angles
        // going down from π to 0.
        line.addArc(center: point(52.5, 50.5), radius: radius, startAngle: .pi, endAngle: 0, clockwise: true)
        line.addLine(to: point(72.5, 30.5))
        line.move(to: point(72.5, 30.5))
        line.addLine(to: point(72.5, 70.5))
        line.move(to: point(96.5, 30.5))
        line.addLine(to: point(96.5, 70.5))
        line.move(to: point(96.5, 50.5))
        line.addArc(center: point(116.5, 50.5), radius: radius, startAngle: .pi, endAngle: 2 * .pi, clockwise: false)
        line.addLine(to: point(136.5, 70.5))
        return line
    }()

    /// The lone l: one upright, its round ends inside 68% of the plate.
    public static let l: CGPath = {
        let line = CGMutablePath()
        let half = 824 * 0.34
        line.move(to: CGPoint(x: 512, y: 512 - half + lPen / 2))
        line.addLine(to: CGPoint(x: 512, y: 512 + half - lPen / 2))
        return line
    }()

    public static func line(small: Bool) -> CGPath { small ? l : word }
    public static func pen(small: Bool) -> CGFloat { small ? lPen : wordPen }

    /// The u's and n's centres, for the blueprint's construction lines.
    static let uCentre = point(52.5, 50.5)
    static let nCentre = point(116.5, 50.5)
}

/// The wordmark sampled onto a grid over the plate: every cell, and
/// whether its centre falls inside the stroke, as a canvas's
/// isPointInStroke answers it. Each pixel icon draws these cells its own
/// way; the sampler is this one, worked out once for each grid.
public enum PixelGrid {
    public struct Cell: Equatable, Sendable {
        /// Its top left corner and side, in the icon's space.
        public let x: CGFloat
        public let y: CGFloat
        public let side: CGFloat
        /// Its column and row.
        public let i: Int
        public let j: Int
        public let on: Bool
    }

    /// The gallery's default cells: 32 across for the word, about 19 for the l.
    public static func side(small: Bool) -> CGFloat { small ? 44 : 25.75 }

    private static var kept: [String: [Cell]] = [:]
    private static let lock = NSLock()

    public static func cells(small: Bool, side: CGFloat? = nil) -> [Cell] {
        let side = side ?? Self.side(small: small)
        let key = "\(small ? "s" : "b")\(side)"
        lock.lock()
        defer { lock.unlock() }
        if let cells = kept[key] { return cells }
        let stroke = Wordmark.line(small: small).copy(strokingWithWidth: Wordmark.pen(small: small),
                                                      lineCap: .round, lineJoin: .round, miterLimit: 10)
        var out: [Cell] = []
        // Stepped as the gallery steps, by adding, so the last row and
        // column fall where its did.
        var j = 0
        var y = Double(100) + Double(side) / 2
        while y < 924 {
            var i = 0
            var x = Double(100) + Double(side) / 2
            while x < 924 {
                let on = stroke.contains(CGPoint(x: x, y: y), using: .winding)
                out.append(Cell(x: CGFloat(x) - side / 2, y: CGFloat(y) - side / 2, side: side, i: i, j: j, on: on))
                i += 1
                x += Double(side)
            }
            j += 1
            y += Double(side)
        }
        kept[key] = out
        return out
    }

    public static func lit(small: Bool, side: CGFloat? = nil) -> [Cell] {
        cells(small: small, side: side).filter(\.on)
    }
}
