import SwiftUI
import AppKit

// A space's gradient: two or three colours instead of one, the way Arc and
// Ardia theme a space. Only for whoever wants one (the space's menu ›
// Colour…, see SpaceLookPicker below): a space without one is washed with its colour, or
// nothing, exactly as before, and reads and writes spaces.json as it
// always did. Removing it gives the space back its colour.
//
// The gradient takes the colour's place wherever the wash is drawn — the
// column or the strip, the bookmarks bar, the ground around the page's
// card — at the same strength (Spaces.washLight, washDark). It runs across
// the window, not across each of those on its own, so where the column
// meets the ground the colours carry on.
//
// The colours are mixed in OKLab, keeping the chroma of the ends, so the
// middle of blue to orange is as bright and as coloured as they are rather
// than a grey. Each colour's lightness is held to the band the plain
// colours sit in: whatever is picked, the wash moves the ground no further
// than they do, and the greys of the live tab and the one under the
// pointer keep their step from it.
//
// Drawn once, as a gradient of stops; nothing moves while it stays, and a
// change crossfades once, as the colour's does. The grain is one small
// tile of noise, made once and laid over it.

struct SpaceGradient: Codable, Equatable, Hashable {
    /// The colours in the order they run, "#RRGGBB" in sRGB: two or three.
    var colours: [String]
    /// The way it runs, in degrees as CSS has them: 0 up, 90 right, 180 down.
    var angle: Double
    /// A faint, still grain over it.
    var grain: Bool

    static let defaultAngle: Double = 135
    static let most = 3

    init(colours: [String], angle: Double = SpaceGradient.defaultAngle, grain: Bool = false) {
        self.colours = colours
        self.angle = angle
        self.grain = grain
    }

    private enum CodingKeys: String, CodingKey { case colours, angle, grain }

    /// Never fails: a gradient that doesn't read is no gradient (see
    /// `usable`), and the space keeps its colour. Failing here would fail
    /// the whole list of spaces.
    init(from decoder: Decoder) throws {
        let fields = try? decoder.container(keyedBy: CodingKeys.self)
        colours = (try? fields?.decodeIfPresent([String].self, forKey: .colours)) ?? []
        angle = (try? fields?.decodeIfPresent(Double.self, forKey: .angle)).flatMap { $0?.isFinite == true ? $0 : nil } ?? Self.defaultAngle
        grain = (try? fields?.decodeIfPresent(Bool.self, forKey: .grain)) ?? false
    }

    /// The colours as drawn: the first three that read, each held to the
    /// wash's band of lightness and chroma.
    var drawn: [OKLab] {
        Array(colours.compactMap(OKLab.init(hex:)).prefix(Self.most)).map(\.held)
    }

    /// Two colours or more that read; otherwise the space's colour stands.
    var usable: Bool { drawn.count >= 2 }

    /// What the gradient is drawn with: its colours mixed in OKLab at
    /// `count` stops, evenly spaced. SwiftUI blends between neighbours,
    /// which are close enough that how it blends doesn't show.
    func stops(count: Int = 24, strength: SpaceStrength = .subtle, dark: Bool = false) -> [Gradient.Stop] {
        let lab = drawn.map { strength.tone($0, dark: dark) }
        guard lab.count >= 2 else { return [] }
        return (0..<count).map { step in
            let t = Double(step) / Double(count - 1)
            let (r, g, b) = OKLab.along(lab, at: t).srgb
            return Gradient.Stop(color: Color(.sRGB, red: r, green: g, blue: b), location: t)
        }
    }

    /// Its first colour as drawn: for the space's dot and its menu.
    var lead: Color? {
        drawn.first.map { lab in let (r, g, b) = lab.srgb; return Color(.sRGB, red: r, green: g, blue: b) }
    }

    /// Where it starts and ends, as unit points of a box at `frame` in a
    /// window `room` big: the line through the window's middle at `angle`,
    /// long enough that the window's corners lie on its ends, as in CSS.
    /// The column, the bars and the ground then each show their part of
    /// one gradient. No room (drawn off screen) is the box alone.
    func points(frame: CGRect, room: CGSize) -> (start: UnitPoint, end: UnitPoint) {
        let box = room.width > 0 && room.height > 0 ? CGRect(origin: .zero, size: room) : CGRect(origin: frame.origin, size: frame.size)
        let radians = angle * .pi / 180
        let dx = sin(radians), dy = -cos(radians)
        let length = abs(box.width * dx) + abs(box.height * dy)
        let mid = CGPoint(x: box.midX, y: box.midY)
        let start = CGPoint(x: mid.x - dx * length / 2, y: mid.y - dy * length / 2)
        let end = CGPoint(x: mid.x + dx * length / 2, y: mid.y + dy * length / 2)
        func unit(_ p: CGPoint) -> UnitPoint {
            UnitPoint(x: frame.width > 0 ? (p.x - frame.minX) / frame.width : 0,
                      y: frame.height > 0 ? (p.y - frame.minY) / frame.height : 0)
        }
        return (unit(start), unit(end))
    }

    // MARK: - choices

    /// The colours the editor offers: twelve hues at one lightness and
    /// chroma, so each washes as strongly as the next, and two quiet ones.
    static let swatches: [(name: String, hex: String)] = {
        let hues: [(String, Double)] = [
            ("Red", 25), ("Orange", 55), ("Amber", 85), ("Lime", 125), ("Green", 150), ("Teal", 185), ("Cyan", 215),
            ("Blue", 250), ("Indigo", 275), ("Violet", 300), ("Magenta", 330), ("Pink", 355),
        ]
        return hues.map { ($0.0, OKLab(lightness: 0.70, chroma: 0.14, hue: $0.1).hex) }
            + [("Graphite", OKLab(lightness: 0.62, chroma: 0.015, hue: 260).hex),
               ("Sand", OKLab(lightness: 0.78, chroma: 0.045, hue: 75).hex)]
    }()

    private static func swatch(_ name: String) -> String { swatches.first { $0.name == name }?.hex ?? "#808080" }

    static let presets: [(name: String, gradient: SpaceGradient)] = [
        ("Sunrise", SpaceGradient(colours: [swatch("Amber"), swatch("Pink")])),
        ("Lagoon", SpaceGradient(colours: [swatch("Teal"), swatch("Blue")])),
        ("Orchard", SpaceGradient(colours: [swatch("Lime"), swatch("Teal")])),
        ("Dusk", SpaceGradient(colours: [swatch("Indigo"), swatch("Magenta"), swatch("Orange")])),
        ("Glacier", SpaceGradient(colours: [swatch("Cyan"), swatch("Indigo")])),
        ("Ember", SpaceGradient(colours: [swatch("Red"), swatch("Amber")])),
        // Six more, added after the first six so a space that wears one of
        // those is still known by its place (SpaceLookChoice.preset).
        ("Peach", SpaceGradient(colours: [swatch("Orange"), swatch("Pink")])),
        ("Aurora", SpaceGradient(colours: [swatch("Green"), swatch("Cyan"), swatch("Violet")])),
        ("Berry", SpaceGradient(colours: [swatch("Magenta"), swatch("Violet")])),
        ("Harbour", SpaceGradient(colours: [swatch("Graphite"), swatch("Blue")])),
        ("Dune", SpaceGradient(colours: [swatch("Sand"), swatch("Amber"), swatch("Red")])),
        ("Meadow", SpaceGradient(colours: [swatch("Lime"), swatch("Green"), swatch("Teal")])),
    ]

    /// A first gradient for a space: its colour, if it has one, into the
    /// hue beside it; Lagoon otherwise.
    static func starting(from colour: Int) -> SpaceGradient {
        let from = ["", "Blue", "Green", "Orange", "Red", "Violet"]
        let to = ["", "Violet", "Teal", "Pink", "Amber", "Pink"]
        guard from.indices.contains(colour), colour > 0 else { return presets[1].gradient }
        return SpaceGradient(colours: [swatch(from[colour]), swatch(to[colour])])
    }
}

/// The three strengths the picker had before the dial (see SpaceStrength),
/// as spaces.json and sync kept them: "subtle", "rich", "vivid". Still
/// written beside the dial, as its nearest step, so a Search from before
/// the dial washes a space about as strongly as this one does, and one
/// that changes it is heard (see Space.washStrength). Nil in spaces.json
/// is Subtle, so a list from before reads and writes as it did.
enum StrengthStep: String, CaseIterable, Codable, Hashable {
    case subtle, rich, vivid

    var name: String {
        switch self {
        case .subtle: return "Subtle"
        case .rich: return "Rich"
        case .vivid: return "Vivid"
        }
    }

    /// Never fails: a step a newer Search writes, or one that doesn't
    /// read, is Subtle. Failing here would fail the whole list of spaces.
    init(from decoder: Decoder) throws {
        let text = try? decoder.singleValueContainer().decode(String.self)
        self = text.flatMap(StrengthStep.init(rawValue:)) ?? .subtle
    }

    /// Where the step stands on the dial: its look exactly, there.
    var level: Double {
        switch self {
        case .subtle: return 0
        case .rich: return 0.5
        case .vivid: return 0.75
        }
    }

    /// The step a place on the dial is nearest; halfway, the stronger.
    static func nearest(_ level: Double) -> StrengthStep {
        level < 0.25 ? .subtle : level < 0.625 ? .rich : .vivid
    }
}

/// How strongly a space's colour or gradient washes the chrome: a place on
/// a dial from 0, the faint wash every space had, to 1, most of the colour
/// on the chrome, as Arc's dial goes "all the way up to eleven" (the
/// Colour… picker's Strength). The three steps the picker had before sit on
/// it at 0, 0.5 and 0.75 (StrengthStep.level) and draw there exactly as
/// they did; between and past them every amount follows from theirs, so
/// turning it is one smooth run with no step to see.
///
/// Stronger, the wash stays on its side of the window's appearance: in a
/// light window a deeper tint the ink still reads on, in a dark one a deep
/// colour the light ink reads on. So the column's ink never has to turn
/// over; the colour's lightness is held further for that (`tone`), and the
/// greys and the tab titles are black or white with alpha (see Greys),
/// keeping their step from whatever ground they land on. Checked against
/// the worst colours, all along the dial, in SpaceGradientTests.
struct SpaceStrength: Hashable, Codable {
    /// 0 to 1; anything else is brought inside, and what isn't a number is 0.
    let level: Double

    init(_ level: Double) {
        self.level = level.isFinite ? min(max(level, 0), 1) : 0
    }

    init(_ step: StrengthStep) { self.init(step.level) }

    static let subtle = SpaceStrength(.subtle)
    static let rich = SpaceStrength(.rich)
    static let vivid = SpaceStrength(.vivid)
    /// The dial's top.
    static let most = SpaceStrength(1)

    /// A place the dial's knob was pulled to: on a step when it is within
    /// a hair of one, so Subtle, Rich and Vivid are each to be had exactly.
    init(snapping level: Double) {
        let step = StrengthStep.allCases.first { abs($0.level - level) <= Self.snap }
        self.init(step?.level ?? level)
    }

    /// How near a step the knob lands on it: about two points of the
    /// picker's dial.
    static let snap = 0.015

    /// The step a Search from before the dial is told (StrengthStep).
    var step: StrengthStep { .nearest(level) }

    /// The step's name exactly on one, a percentage between.
    var name: String {
        if level == step.level { return step.name }
        return "\(Int((level * 100).rounded()))%"
    }

    /// Never fails: a dial that doesn't read is 0, and then the space's
    /// step stands (Space.washStrength). Failing here would fail the
    /// whole list of spaces.
    init(from decoder: Decoder) throws {
        self.init((try? decoder.singleValueContainer().decode(Double.self)) ?? 0)
    }

    func encode(to encoder: Encoder) throws {
        var one = encoder.singleValueContainer()
        try one.encode(level)
    }

    /// What the dial sets at each of its marks: the three steps as they
    /// always were, and the top. Between two marks each amount runs evenly
    /// from the one's to the other's.
    private struct Mark {
        let level: Double
        /// How much of the colour the chrome wears, light and dark.
        let light: Double, dark: Double
        /// How much more chroma the colour takes.
        let boost: Double
        /// The lightness the colour is held to, light and dark.
        let lightBand: ClosedRange<Double>, darkBand: ClosedRange<Double>
        /// The grain, as a share of its own.
        let grain: Double
    }

    /// Past Vivid the chrome wears more of the colour, still on its side
    /// of the appearance: a light colour in a light window (no darker than
    /// 0.72) and a deep one in a dark window (0.42 to 0.51). The top is as
    /// far as that goes with the column's ink as it is: a tab's quiet
    /// title, the live tab's grey and the pointer's are black or white
    /// over the ground at a set alpha (Greys), and on a ground any nearer
    /// the middle they lose their step from it. Held any lighter or deeper
    /// instead, sRGB has less chroma to give, and a stronger place came out
    /// paler than the one before it. So in a light window the ground moves
    /// about two thirds again as far from the bare column as at Vivid; in a
    /// dark one, already at the quiet title's 4:1 at Vivid, the colour
    /// grows richer at about the same distance (SpaceGradientTests,
    /// SpaceDialDrawnTests). Further would take greys that deepen with the
    /// dial.
    private static let marks: [Mark] = [
        Mark(level: 0, light: Spaces.washLight, dark: Spaces.washDark, boost: 1, lightBand: 0...1, darkBand: 0...1, grain: 1),
        Mark(level: 0.5, light: 0.18, dark: 0.22, boost: 1.15, lightBand: 0...1, darkBand: 0...0.72, grain: 1.25),
        Mark(level: 0.75, light: 0.30, dark: 0.40, boost: 1.3, lightBand: 0.62...1, darkBand: 0.48...0.58, grain: 1.5),
        Mark(level: 1, light: 0.54, dark: 0.50, boost: 1.45, lightBand: 0.72...1, darkBand: 0.42...0.51, grain: 2),
    ]

    /// An amount at this place on the dial: a mark's own exactly on it, so
    /// the three steps draw as they did, and evenly between.
    private func along(_ value: (Mark) -> Double) -> Double {
        let marks = Self.marks
        if let on = marks.first(where: { $0.level == level }) { return value(on) }
        guard let after = marks.firstIndex(where: { $0.level > level }), after > 0 else { return value(marks[marks.count - 1]) }
        let a = marks[after - 1], b = marks[after]
        let t = (level - a.level) / (b.level - a.level)
        return value(a) + (value(b) - value(a)) * t
    }

    /// How much of the colour the chrome wears. Subtle is the colour's
    /// wash as it always was (Spaces.washLight, washDark).
    func opacity(dark: Bool) -> Double {
        along { dark ? $0.dark : $0.light }
    }

    /// The colour as this strength washes with it: more chroma, and its
    /// lightness held so the washed ground stays light in a light window
    /// (Vivid: no darker than 0.62) and deep in a dark one (Rich: no
    /// lighter than 0.72, Vivid: 0.48 to 0.58). Subtle is the colour as held.
    func tone(_ colour: OKLab, dark: Bool) -> OKLab {
        let boost = along(\.boost)
        let low = along { dark ? $0.darkBand.lowerBound : $0.lightBand.lowerBound }
        let high = along { dark ? $0.darkBand.upperBound : $0.lightBand.upperBound }
        // No more chroma than the band allows a colour, however strong: a
        // blue already near it would otherwise wash the column royal blue.
        let chroma = colour.chroma, wanted = min(chroma * boost, max(chroma, OKLab.mostChroma))
        let scale = chroma > 1e-9 ? wanted / chroma : 1
        return OKLab(L: min(max(colour.L, low), high), a: colour.a * scale, b: colour.b * scale)
    }

    /// The grain, a touch stronger on a stronger colour, or it is lost in it.
    func grain(dark: Bool) -> Double {
        (dark ? Grain.dark : Grain.light) * along(\.grain)
    }
}

extension Space {
    /// How strongly it washes the chrome: its place on the dial, or, for a
    /// space from before the dial, its step's (Subtle unless chosen). A
    /// dial whose nearest step isn't the space's step was left behind by a
    /// Search from before the dial changing the step, which it alone could
    /// see: the step is the newer word then.
    var washStrength: SpaceStrength {
        let step = strength ?? .subtle
        if let dial, dial.step == step { return dial }
        return SpaceStrength(step)
    }

    /// Washed at STRENGTH from now on: its nearest step, which a Search
    /// from before the dial reads, and the dial itself only when it is off
    /// that step. Subtle is kept as none, so a space on one of the steps
    /// reads and writes as before. Nil is Subtle.
    mutating func wear(_ strength: SpaceStrength?) {
        let strength = strength ?? .subtle, step = strength.step
        self.strength = step == .subtle ? nil : step
        dial = strength.level == step.level ? nil : strength
    }
}

/// How much grain lies over a space's colour or gradient: 0, none, to 1,
/// coarse and plain to see (the Colour… picker's Grain). Up to `legacy`
/// the grain is the fine one there always was, fainter; past it, it grows
/// coarser as well as stronger (Grain.share, Grain.scale).
///
/// A gradient kept the grain as on or off (SpaceGradient.grain), and still
/// does, for a Search from before the amount: on is `legacy`, drawn
/// exactly as it was. Read through Space.washGrain, which hears that
/// switch turned by a Search from before.
struct SpaceGrain: Hashable, Codable {
    /// 0 to 1; anything else is brought inside, and what isn't a number is 0.
    let amount: Double

    init(_ amount: Double) {
        self.amount = amount.isFinite ? min(max(amount, 0), 1) : 0
    }

    /// The grain a gradient's switch turned on: the one there was.
    static let legacy = 0.3

    /// Never fails: an amount that doesn't read is none, and then the
    /// gradient's switch stands. Failing here would fail the whole list.
    init(from decoder: Decoder) throws {
        self.init((try? decoder.singleValueContainer().decode(Double.self)) ?? 0)
    }

    func encode(to encoder: Encoder) throws {
        var one = encoder.singleValueContainer()
        try one.encode(amount)
    }
}

/// Whether a space's window is light, dark, or as the rest of the app is
/// (Settings › Appearance, which follows the Mac unless told otherwise),
/// as Arc lets a space be. Switching spaces switches the window: the
/// window's own appearance is set while the space on screen asks for one,
/// and given back to the app's when it doesn't (Browser.wearSpaceAppearance).
enum SpaceAppearance: String, CaseIterable, Codable, Hashable {
    case auto, light, dark

    var name: String {
        switch self {
        case .auto: return "Auto"
        case .light: return "Light"
        case .dark: return "Dark"
        }
    }

    var symbol: String {
        switch self {
        case .auto: return "circle.lefthalf.filled"
        case .light: return "sun.max"
        case .dark: return "moon"
        }
    }

    /// What the window is told to be; nothing for Auto, which leaves it to
    /// the app's (Look.apply).
    var appearance: NSAppearance? {
        switch self {
        case .auto: return nil
        case .light: return NSAppearance(named: .aqua)
        case .dark: return NSAppearance(named: .darkAqua)
        }
    }

    /// Whether the space's window is dark, asked from the picker: by what the
    /// space asks for, since the picker's popover may be as the Mac is, and
    /// for Auto by the app's, which the picker wears itself.
    func isDark(or scheme: ColorScheme) -> Bool {
        switch self {
        case .auto: return scheme == .dark
        case .light: return false
        case .dark: return true
        }
    }

    /// Never fails: one a newer Search writes, or one that doesn't read,
    /// is Auto, the window as it always was. Failing here would fail the
    /// whole list of spaces.
    init(from decoder: Decoder) throws {
        let text = try? decoder.singleValueContainer().decode(String.self)
        self = text.flatMap(SpaceAppearance.init(rawValue:)) ?? .auto
    }
}

extension Space {
    /// How much grain lies over its colour or gradient: its amount, or,
    /// for a space from before the amount, its gradient's switch's
    /// (SpaceGrain.legacy when on). An amount the switch disagrees with
    /// was left behind by a Search from before the amount turning the
    /// switch, which it alone could see: the switch is the newer word then.
    var washGrain: Double {
        let switched = gradient.flatMap { $0.usable ? $0.grain : nil }
        if let grain, switched == nil || switched == (grain.amount > 0) { return grain.amount }
        return switched == true ? SpaceGrain.legacy : 0
    }

    /// Grained at AMOUNT from now on, the gradient's switch with it for a
    /// Search from before the amount. None is kept as none, so a space
    /// with no grain reads and writes as before.
    /// The grain it shows, written down as its own amount before what it
    /// wears changes: a gradient's switch alone (a space from before the
    /// amount) would go with the gradient, and a colour has none.
    mutating func keepGrain() {
        let amount = washGrain
        let kept: SpaceGrain? = amount > 0 ? SpaceGrain(amount) : nil
        if grain != kept { grain = kept }
    }

    mutating func wearGrain(_ amount: Double) {
        let grain = SpaceGrain(amount)
        self.grain = grain.amount > 0 ? grain : nil
        if gradient != nil { gradient?.grain = grain.amount > 0 }
    }

    /// Light, dark, or as the app is: nil, as every space from before
    /// has, is Auto.
    var windowAppearance: SpaceAppearance { appearance ?? .auto }
}

/// What a space washes the chrome with: one of Spaces.colours, a colour
/// of its own, or its gradient. Nil is nothing at all, the look every
/// space had before.
enum SpaceLook: Equatable {
    case colour(Int)
    /// As drawn: held to the wash's band, as a gradient's colours are.
    case own(OKLab)
    case gradient(SpaceGradient)
}

extension Space {
    var look: SpaceLook? {
        if let gradient, gradient.usable { return .gradient(gradient) }
        if let own { return .own(own) }
        return colour > 0 && Spaces.colours.indices.contains(colour) ? .colour(colour) : nil
    }

    /// Its colour of its own as drawn, held to the wash's band so any
    /// colour picked washes no further than the plain ones do; nil for
    /// none, for one that doesn't read, and for one whose nearest colour
    /// is no longer the space's: a Search from before own colours picked
    /// another there, and that is the newer choice.
    var own: OKLab? {
        guard let lab = ownColour.flatMap(OKLab.init(hex:))?.held, Spaces.nearest(lab) == colour else { return nil }
        return lab
    }
}

// MARK: - OKLab

/// A colour in Björn Ottosson's OKLab: L from black (0) to white (1), a and
/// b its two opponent axes. Even steps in it look even, which sRGB's don't.
struct OKLab: Equatable {
    var L: Double
    var a: Double
    var b: Double

    init(L: Double, a: Double, b: Double) { self.L = L; self.a = a; self.b = b }

    init(lightness: Double, chroma: Double, hue degrees: Double) {
        let h = degrees * .pi / 180
        self.init(L: lightness, a: chroma * cos(h), b: chroma * sin(h))
    }

    init(r: Double, g: Double, b blue: Double) {
        func linear(_ c: Double) -> Double { c <= 0.04045 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4) }
        let (lr, lg, lb) = (linear(r), linear(g), linear(blue))
        let l = cbrt(0.4122214708 * lr + 0.5363325363 * lg + 0.0514459929 * lb)
        let m = cbrt(0.2119034982 * lr + 0.6806995451 * lg + 0.1073969566 * lb)
        let s = cbrt(0.0883024619 * lr + 0.2817188376 * lg + 0.6299787005 * lb)
        L = 0.2104542553 * l + 0.7936177850 * m - 0.0040720468 * s
        a = 1.9779984951 * l - 2.4285922050 * m + 0.4505937099 * s
        b = 0.0259040371 * l + 0.7827717662 * m - 0.8086757660 * s
    }

    /// "#RRGGBB" or "RRGGBB"; nil for anything else.
    init?(hex: String) {
        var text = hex.trimmingCharacters(in: .whitespaces)
        if text.hasPrefix("#") { text.removeFirst() }
        guard text.count == 6, text.allSatisfy(\.isHexDigit), let value = UInt32(text, radix: 16) else { return nil }
        self.init(r: Double((value >> 16) & 0xFF) / 255, g: Double((value >> 8) & 0xFF) / 255, b: Double(value & 0xFF) / 255)
    }

    var chroma: Double { (a * a + b * b).squareRoot() }

    /// Linear sRGB, unclamped: outside 0…1 is outside what sRGB can show.
    var linear: (Double, Double, Double) {
        let l = pow(L + 0.3963377774 * a + 0.2158037573 * b, 3)
        let m = pow(L - 0.1055613458 * a - 0.0638541728 * b, 3)
        let s = pow(L - 0.0894841775 * a - 1.2914855480 * b, 3)
        return (4.0767416621 * l - 3.3077115913 * m + 0.2309699292 * s,
                -1.2684380046 * l + 2.6097574011 * m - 0.3413193965 * s,
                -0.0041960863 * l - 0.7034186147 * m + 1.7076147010 * s)
    }

    /// Whether sRGB can show it as it is.
    var inGamut: Bool {
        let (r, g, b) = linear
        let e = 1e-6
        return r >= -e && r <= 1 + e && g >= -e && g <= 1 + e && b >= -e && b <= 1 + e
    }

    /// Gamma-encoded sRGB, 0…1. A colour sRGB can't show keeps its
    /// lightness and hue and loses only as much chroma as it must.
    var srgb: (Double, Double, Double) {
        var colour = self
        if !inGamut {
            var low = 0.0, high = 1.0
            for _ in 0..<16 {
                let mid = (low + high) / 2
                if OKLab(L: L, a: a * mid, b: b * mid).inGamut { low = mid } else { high = mid }
            }
            colour = OKLab(L: L, a: a * low, b: b * low)
        }
        func encode(_ c: Double) -> Double {
            let c = min(max(c, 0), 1)
            return c <= 0.0031308 ? 12.92 * c : 1.055 * pow(c, 1 / 2.4) - 0.055
        }
        let (r, g, b) = colour.linear
        return (encode(r), encode(g), encode(b))
    }

    var hex: String {
        let (r, g, b) = srgb
        return String(format: "#%02X%02X%02X", Int((r * 255).rounded()), Int((g * 255).rounded()), Int((b * 255).rounded()))
    }

    /// The band a wash colour is held to: the plain colours' own, about
    /// 0.6 to 0.8. A near-black or near-white washed at their strength
    /// would move the ground as far as the grey of the live tab is from it.
    static let lightnessBand = 0.56...0.80
    static let mostChroma = 0.20

    var held: OKLab {
        let lightness = min(max(L, Self.lightnessBand.lowerBound), Self.lightnessBand.upperBound)
        let scale = chroma > Self.mostChroma ? Self.mostChroma / chroma : 1
        return OKLab(L: lightness, a: a * scale, b: b * scale)
    }

    /// Between `self` and `other` at t: straight across OKLab for the hue,
    /// with the chroma going evenly from one end's to the other's, so the
    /// middle is no greyer than the ends.
    func mix(_ other: OKLab, _ t: Double) -> OKLab {
        var out = OKLab(L: L + (other.L - L) * t, a: a + (other.a - a) * t, b: b + (other.b - b) * t)
        let wanted = chroma + (other.chroma - chroma) * t
        let has = out.chroma
        if has > 1e-4 { out.a *= wanted / has; out.b *= wanted / has }
        return out
    }

    /// Along a run of colours, evenly spaced, at t in 0…1.
    static func along(_ colours: [OKLab], at t: Double) -> OKLab {
        guard colours.count > 1 else { return colours.first ?? OKLab(L: 0.7, a: 0, b: 0) }
        let spot = min(max(t, 0), 1) * Double(colours.count - 1)
        let at = min(Int(spot), colours.count - 2)
        return colours[at].mix(colours[at + 1], spot - Double(at))
    }
}

extension Color {
    /// "#RRGGBB"; anything else is a mid grey rather than a crash.
    init(hex: String) {
        let c = Color.channels(hex)
        self.init(red: c.0, green: c.1, blue: c.2)
    }

    var hex: String {
        guard let c = NSColor(self).usingColorSpace(.sRGB) else { return "#888888" }
        return String(format: "#%02X%02X%02X", Int((c.redComponent * 255).rounded()),
                      Int((c.greenComponent * 255).rounded()), Int((c.blueComponent * 255).rounded()))
    }

    private static func channels(_ hex: String) -> (Double, Double, Double) {
        let digits = hex.hasPrefix("#") ? String(hex.dropFirst()) : hex
        guard digits.count == 6, let n = UInt32(digits, radix: 16) else { return (0.53, 0.53, 0.53) }
        return (Double((n >> 16) & 255) / 255, Double((n >> 8) & 255) / 255, Double(n & 255) / 255)
    }
}

// MARK: - drawing

/// The window's size, for a gradient to run across the whole of it (see
/// SpaceGradient.points). Zero off screen, where each draws its own.
private struct WashRoomKey: EnvironmentKey {
    static let defaultValue = CGSize.zero
}

/// How strongly the space on screen washes the chrome, its place on the
/// dial, set once for the whole window beside washRoom, so every SpaceWash
/// draws alike.
private struct WashStrengthKey: EnvironmentKey {
    static let defaultValue = SpaceStrength.subtle
}

/// How much grain lies over the wash, the space on screen's (SpaceGrain),
/// set for the whole window beside washStrength.
private struct WashGrainKey: EnvironmentKey {
    static let defaultValue = 0.0
}

extension EnvironmentValues {
    var washGrain: Double {
        get { self[WashGrainKey.self] }
        set { self[WashGrainKey.self] = newValue }
    }

    var washRoom: CGSize {
        get { self[WashRoomKey.self] }
        set { self[WashRoomKey.self] = newValue }
    }

    var washStrength: SpaceStrength {
        get { self[WashStrengthKey.self] }
        set { self[WashStrengthKey.self] = newValue }
    }
}

/// A space's gradient, at the wash's strength. Its grain is laid over it
/// with any colour's (SpaceWash, GrainLayer).
struct GradientWash: View {
    let gradient: SpaceGradient
    let strength: SpaceStrength
    @Environment(\.washRoom) private var room
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        GeometryReader { geo in
            let ends = gradient.points(frame: geo.frame(in: .global), room: room)
            let dark = scheme == .dark
            LinearGradient(stops: gradient.stops(strength: strength, dark: dark), startPoint: ends.start, endPoint: ends.end)
                .opacity(strength.opacity(dark: dark))
        }
        .allowsHitTesting(false)
    }
}

/// A space's grain at AMOUNT (SpaceGrain), over its colour or gradient at
/// the wash's strength: the one tile, faint at first, then drawn larger
/// (Grain.tile(quarters:)), so each grain is coarser, and stronger, as the
/// amount grows. At the
/// gradient's old switch's amount it is the tile as that drew it.
struct GrainLayer: View {
    let amount: Double
    let strength: SpaceStrength
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        GrainTiles(quarters: Grain.quarters(Grain.scale(amount)))
            .opacity(strength.grain(dark: scheme == .dark) * Grain.share(amount))
            .allowsHitTesting(false)
    }
}

/// The grain's tile laid edge to edge by a view of its own: its layer's
/// ground is the tile as a pattern, which Core Animation tiles, and how
/// much of it shows is the layer's opacity. Pulling the Grain or the
/// Strength then changes an opacity, or past the old switch's amount the
/// pattern, and draws nothing here: as a tiled Image, SwiftUI tiled it
/// again on the CPU for every move, over the whole window, and again for
/// every frame of the move's crossfade (Tests/look_pace.py).
struct GrainTiles: NSViewRepresentable {
    /// Each grain's size in quarters of a pixel (Grain.quarters).
    let quarters: Int

    func makeNSView(context: Context) -> Tiles {
        let view = Tiles()
        view.quarters = quarters
        return view
    }

    func updateNSView(_ view: Tiles, context: Context) {
        view.quarters = quarters
    }

    final class Tiles: NSView {
        var quarters = 4 {
            didSet { if quarters != oldValue { needsDisplay = true } }
        }

        override init(frame: NSRect) {
            super.init(frame: frame)
            wantsLayer = true
            layerContentsRedrawPolicy = .onSetNeedsDisplay
        }

        required init?(coder: NSCoder) { nil }

        override var isFlipped: Bool { true }
        override var isOpaque: Bool { false }
        override var wantsUpdateLayer: Bool { true }
        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        override func updateLayer() {
            Grain.laid += 1
            layer?.backgroundColor = Grain.pattern(quarters: quarters)
        }

        /// Drawn into a picture rather than on screen (cacheDisplay): tile
        /// by tile, smoothed as Core Animation draws the pattern up.
        override func draw(_ dirty: NSRect) {
            NSGraphicsContext.current?.imageInterpolation = .medium
            let tile = Grain.tile(quarters: quarters)
            let size = tile.size
            guard size.width > 0, size.height > 0 else { return }
            var y = (dirty.minY / size.height).rounded(.down) * size.height
            while y < dirty.maxY {
                var x = (dirty.minX / size.width).rounded(.down) * size.width
                while x < dirty.maxX {
                    tile.draw(in: NSRect(x: x, y: y, width: size.width, height: size.height))
                    x += size.width
                }
                y += size.height
            }
        }
    }
}

/// The grain: noise, half lighter and half darker than what is under it,
/// in one tile made the first time it is wanted, and tiled. Never moves.
enum Grain {
    /// How much of the tile shows. Faint enough to be felt, not seen as dots.
    static let light = 0.035
    static let dark = 0.04

    /// How much of the tile shows at AMOUNT, as a share of the old
    /// switch's: up to it, evenly from none; past it, up to four times as
    /// much at the top, where the grains are three times as large and
    /// would otherwise read paler, spread over more of the ground.
    static func share(_ amount: Double) -> Double {
        let amount = SpaceGrain(amount).amount, legacy = SpaceGrain.legacy
        if amount <= legacy { return amount / legacy }
        return 1 + 3 * (amount - legacy) / (1 - legacy)
    }

    /// How large each grain is drawn at AMOUNT, against the tile's one
    /// pixel: one up to the old switch's amount, then growing evenly to
    /// three at the top.
    static func scale(_ amount: Double) -> CGFloat {
        let amount = SpaceGrain(amount).amount, legacy = SpaceGrain.legacy
        if amount <= legacy { return 1 }
        return CGFloat(1 + 2 * (amount - legacy) / (1 - legacy))
    }

    @MainActor static let tile: NSImage = {
        let side = 128
        // The same noise every launch: a little generator of our own.
        var seed: UInt32 = 0x9E3779B9
        func next() -> Double {
            seed ^= seed << 13; seed ^= seed >> 17; seed ^= seed << 5
            return Double(seed) / Double(UInt32.max)
        }
        let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: side, pixelsHigh: side, bitsPerSample: 8,
                                   samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                                   bytesPerRow: side * 4, bitsPerPixel: 32)
        if let pixels = rep?.bitmapData {
            for i in 0..<(side * side) {
                // Premultiplied: white or black, by how far from the middle.
                let v = next() * 2 - 1
                let alpha = UInt8(min(abs(v), 1) * 255)
                let ink: UInt8 = v > 0 ? alpha : 0
                pixels[i * 4] = ink; pixels[i * 4 + 1] = ink; pixels[i * 4 + 2] = ink; pixels[i * 4 + 3] = alpha
            }
        }
        // Two pixels a point: one grain to a pixel on a Retina screen.
        let image = NSImage(size: NSSize(width: side / 2, height: side / 2))
        if let rep { image.addRepresentation(rep) }
        return image
    }()

    /// SCALE to the nearest quarter of a pixel: the sizes the tile is made at.
    static func quarters(_ scale: CGFloat) -> Int {
        Int((max(scale, 1) * 4).rounded())
    }

    /// How many times a grain's layer was given its pattern (GrainTiles):
    /// once, however far the Grain or the Strength is pulled, until the
    /// grains grow. The tests read it (SpaceWashTests).
    @MainActor static var laid = 0

    /// The tile at QUARTERS as a pattern for a layer's ground. Each made once.
    @MainActor static func pattern(quarters: Int) -> CGColor {
        if let made = patterns[quarters] { return made }
        let made = NSColor(patternImage: tile(quarters: quarters)).cgColor
        patterns[quarters] = made
        return made
    }

    @MainActor private static var patterns: [Int: CGColor] = [:]

    /// The tile with each grain QUARTERS quarters of a pixel across: the
    /// same noise said larger, smoothed between its pixels as it is drawn
    /// up, so a coarse grain reads as grain rather than as squares. Each
    /// made once.
    @MainActor static func tile(quarters: Int) -> NSImage {
        guard quarters > 4 else { return tile }
        if let made = scaled[quarters] { return made }
        let size = NSSize(width: tile.size.width * CGFloat(quarters) / 4, height: tile.size.height * CGFloat(quarters) / 4)
        let image = NSImage(size: size)
        for rep in tile.representations { image.addRepresentation(rep) }
        scaled[quarters] = image
        return image
    }

    @MainActor private static var scaled: [Int: NSImage] = [:]
}

// MARK: - choosing

/// What a space wears, as the picker names it: nothing, one of the colours,
/// one of the ready-made gradients, or a gradient of one's own.
enum SpaceLookChoice: Hashable {
    case none
    case colour(Int)
    /// A colour of its own, from the well.
    case own
    case preset(Int)
    case custom
}

extension Space {
    var lookChoice: SpaceLookChoice {
        if let gradient, gradient.usable {
            let at = SpaceGradient.presets.firstIndex { $0.gradient.colours == gradient.colours }
            return at.map(SpaceLookChoice.preset) ?? .custom
        }
        if own != nil { return .own }
        return colour > 0 && Spaces.colours.indices.contains(colour) ? .colour(colour) : .none
    }

    /// What the picker's preview says it is.
    var lookName: String {
        switch lookChoice {
        case .none: return "No colour"
        case .colour(let colour): return Spaces.colourNames[colour]
        case .own: return "Custom colour"
        case .preset(let at): return SpaceGradient.presets[at].name
        case .custom: return "Custom gradient"
        }
    }
}

extension Browser {
    /// A choice in the picker, made to the space at once: the window is the
    /// preview. A colour (or none) takes the gradient away; a ready-made
    /// gradient keeps the direction and grain the space's gradient had.
    func chooseLook(_ id: UUID, _ choice: SpaceLookChoice) {
        guard let at = spaces.firstIndex(where: { $0.id == id }) else { return }
        // The grain is the space's, whatever it wears (keepGrain).
        keepGrain(at)
        let space = spaces[at]
        let current = space.gradient.flatMap { $0.usable ? $0 : nil }
        switch choice {
        case .none: setSpaceColour(id, to: 0)
        case .colour(let colour): setSpaceColour(id, to: colour)
        case .own: setSpaceOwnColour(id, to: space.ownColour ?? SpaceGradient.swatches[7].hex)
        case .preset(let at):
            guard SpaceGradient.presets.indices.contains(at) else { return }
            setSpaceGradient(id, to: SpaceGradient(colours: SpaceGradient.presets[at].gradient.colours,
                                                   angle: current?.angle ?? SpaceGradient.defaultAngle,
                                                   grain: space.washGrain > 0))
        case .custom:
            setSpaceGradient(id, to: current ?? SpaceGradient.starting(from: space.colour))
        }
    }

    /// The space's own gradient changed by `change`: its current one, or a
    /// first one from its colour.
    func editGradient(_ id: UUID, _ change: (inout SpaceGradient) -> Void) {
        guard let space = spaces.first(where: { $0.id == id }) else { return }
        var gradient = space.gradient.flatMap { $0.usable ? $0 : nil } ?? SpaceGradient.starting(from: space.colour)
        change(&gradient)
        setSpaceGradient(id, to: gradient)
    }

    /// Back to a look as it was: Escape in the picker. The grain and the
    /// appearance as the space kept them, its gradient's switch with it.
    func restoreLook(_ id: UUID, colour: Int, gradient: SpaceGradient?, own: String? = nil, strength: SpaceStrength = .subtle,
                     grain: SpaceGrain? = nil, appearance: SpaceAppearance? = nil) {
        setSpaceColour(id, to: colour)
        if let own, colour > 0 { setSpaceOwnColour(id, to: own) }
        if gradient != nil { setSpaceGradient(id, to: gradient) }
        setSpaceStrength(id, to: strength)
        guard let at = spaces.firstIndex(where: { $0.id == id }),
              spaces[at].grain != grain || spaces[at].appearance != appearance else { return }
        spaces[at].grain = grain
        spaces[at].appearance = appearance
        writeSpaces()
    }
}

// MARK: - the picker

/// The solid colours used by both the Space and tab group pickers.
struct ColourSwatches: View {
    let selected: Int?
    let choose: (Int) -> Void
    static let dot: CGFloat = 22

    var body: some View {
        HStack(spacing: 10) {
            ForEach(Spaces.colours.indices, id: \.self) { index in
                Self.swatch(selected: selected == index, name: Spaces.colourNames[index],
                            action: { choose(index) }) {
                    if index == 0 {
                        ZStack {
                            Circle().strokeBorder(Palette.faint, lineWidth: 1)
                            Rectangle().fill(Palette.faint).frame(width: 1, height: Self.dot - 4)
                                .rotationEffect(.degrees(45))
                        }
                    } else {
                        Circle().fill(Spaces.colours[index])
                    }
                }
            }
        }
    }

    /// One size for every choice: the dot, and a ring round the one chosen.
    /// A fainter ring comes under the pointer, and the dot gives under the
    /// press: there was nothing to say which one a click would take.
    static func swatch(selected: Bool, name: String, action: @escaping () -> Void,
                        @ViewBuilder _ fill: @escaping () -> some View) -> some View {
        Hovered { hovering in
            Button(action: action) {
                fill()
                    .frame(width: Self.dot, height: Self.dot)
                    .padding(3)
                    .overlay(Circle().strokeBorder(selected ? Palette.soft : hovering ? Palette.ring : .clear, lineWidth: 1.5))
                    .contentShape(Circle())
            }
            .buttonStyle(Gives(to: 0.92))
        }
        .help(name)
        .accessibilityLabel(name)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

/// Colour…: everything a space can wear, by its icon and on top of
/// Settings › Appearance. The pad first (SpaceField.swift), on the space's
/// own wash: one to three points of colour dragged about it, the
/// gradient's direction on its rim. Under it a bar: whether the space's
/// window is as the app is, light or dark, and for the points the well
/// for any colour exactly, the minus and the plus. Then the ready-made
/// looks as round chips, all of them at once, and the strength and the
/// grain, each a track that shows what it does, named by a symbol rather
/// than words and a value. In Settings, where there is room, the chips
/// and the amounts stand beside the pad rather than under it.
///
/// Every change is made to the space at once, so the window is the
/// preview too; a click elsewhere keeps it, Escape puts back what was
/// there.
struct SpaceLookPicker: View {
    @ObservedObject var browser: Browser
    let id: UUID
    /// Beside rather than under: Settings' card has the room.
    var wide = false
    /// The point the well and the minus act on.
    @State private var selected = 0
    /// The dial or the grain held: the window follows it, and the list is
    /// written once it is let go (Browser.setSpaceStrength).
    @State private var pulling = false
    /// A drag's steps, which the picker follows (LookDraft).
    @ObservedObject private var draft: LookDraft
    @Environment(\.colorScheme) private var scheme

    static let width: CGFloat = SpaceColourField.size.width + 32
    /// How many chips stand in a row.
    static let chipsAcross = 6

    init(browser: Browser, id: UUID, wide: Bool = false) {
        self.browser = browser
        self.id = id
        self.wide = wide
        draft = browser.lookDraft
    }

    private var space: Space { browser.lookSpace(id) }
    private var choice: SpaceLookChoice { space.lookChoice }

    /// The eight ways a gradient can run, by name: what the rim's knob says
    /// to VoiceOver, and where it lands when let go near one.
    static let directions: [(angle: Double, symbol: String, name: String)] = [
        (0, "arrow.up", "Up"), (45, "arrow.up.right", "Up and right"), (90, "arrow.right", "Right"),
        (135, "arrow.down.right", "Down and right"), (180, "arrow.down", "Down"), (225, "arrow.down.left", "Down and left"),
        (270, "arrow.left", "Left"), (315, "arrow.up.left", "Up and left"),
    ]

    /// The ready-made looks in order: no colour, the five colours, then
    /// the gradients.
    static let looks: [SpaceLookChoice] = [.none] + (1..<Spaces.colours.count).map(SpaceLookChoice.colour)
        + SpaceGradient.presets.indices.map(SpaceLookChoice.preset)

    var body: some View {
        let _ = Bench.count("lookPicker")
        Group {
            if wide {
                HStack(alignment: .top, spacing: 24) {
                    pad
                    VStack(alignment: .leading, spacing: 0) {
                        chips
                        Spacer(minLength: 16)
                        amounts
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .fixedSize(horizontal: false, vertical: true)
            } else {
                VStack(alignment: .leading, spacing: 16) {
                    pad
                    chips
                    amounts
                }
                .padding(16)
                .frame(width: Self.width, alignment: .leading)
            }
        }
        .onChange(of: space.fieldColours.count) { _, count in selected = min(selected, max(count - 1, 0)) }
    }

    // MARK: pieces

    /// The pad, and under it its bar.
    private var pad: some View {
        let size = wide ? SpaceColourField.wideSize : SpaceColourField.size
        return VStack(spacing: 8) {
            SpaceColourField(browser: browser, id: id, selected: $selected, size: size)
            bar.frame(width: size.width)
        }
    }

    /// Under the pad: the space's window as the app is, light or dark,
    /// and for its points the well, the minus and the plus.
    private var bar: some View {
        let colours = space.fieldColours
        return HStack(spacing: 2) {
            ForEach(SpaceAppearance.allCases, id: \.self) { appearance in
                modeButton(appearance)
            }
            Spacer(minLength: 0)
            well(colours)
            round("minus", "Remove the Chosen Colour", enabled: colours.count > 1) {
                let less = ColourField.removing(selected, from: colours)
                browser.setSpacePoints(id, to: less)
                selected = min(selected, less.count - 1)
            }
            round("plus", "Add a Colour", enabled: colours.count < SpaceGradient.most) {
                let more = ColourField.adding(to: colours)
                browser.setSpacePoints(id, to: more)
                selected = more.count - 1
            }
        }
    }

    /// One of the window's three ways, by its symbol: the chosen one on
    /// the grey a pressed button has.
    private func modeButton(_ appearance: SpaceAppearance) -> some View {
        let chosen = space.windowAppearance == appearance
        return Hovered { hovering in
            Button {
                atOnce { browser.setSpaceAppearance(id, to: appearance) }
            } label: {
                Image(systemName: appearance.symbol)
                    .font(.system(size: 12, weight: chosen ? .semibold : .regular))
                    .foregroundStyle(chosen || hovering ? Palette.ink : Palette.muted)
                    .frame(width: 28, height: 28)
                    .background(Circle().fill(chosen ? Palette.fill : .clear))
                    .contentShape(Circle())
            }
            .buttonStyle(Gives(to: 0.9))
        }
        .help(appearance == .auto ? "This space's window as the app is" : "This space's window \(appearance.name.lowercased())")
        .accessibilityLabel("\(appearance.name) window")
        .accessibilityAddTraits(chosen ? .isSelected : [])
        .animation(Motion.quick, value: chosen)
    }

    /// The ready-made looks, every one, as round chips a row of six at a
    /// time: None and the colours, then the gradients. Picking one sets
    /// the pad's points. A drag on the pad or the amounts leaves them be
    /// (LookChips is drawn again only when the look chosen changes).
    private var chips: some View {
        LookChips(choice: choice, spread: wide) { look in
            browser.chooseLook(id, look)
            selected = 0
        }
        .equatable()
    }

    /// The strength and, without glass, the grain; with glass, the glass's
    /// own three amounts as well.
    private var amounts: some View {
        VStack(alignment: .leading, spacing: 12) {
            amount("drop.halffull", "Strength") { strengthControl }
            // On glass the glass's own grain, below, is the grain there is.
            if !browser.glassy {
                amount("aqi.medium", "Grain") { grainControl }
            }
            // With the window as glass (Settings › Appearance › Window ›
            // Glass): how much of the colour lies over it, how much
            // black under that, and its grain.
            // For every space alike, as the glass is the window's.
            if browser.prefs.glass {
                amount("square.on.square.dashed", "Glass Transparency") {
                    TrackSlide(value: Binding(get: { browser.prefs.glassClear }, set: { browser.prefs.glassClear = $0 })) { lit in
                        GlassTrack(lit: lit)
                    }
                    .accessibilityLabel("Glass Transparency")
                }
                darkLayer
                amount("circle.dotted", "Glass Grain") {
                    TrackSlide(value: Binding(get: { browser.prefs.glassGrain }, set: { browser.prefs.glassGrain = $0 })) { lit in
                        GrainTrack(lit: lit)
                    }
                    .accessibilityLabel("Glass Grain")
                }
            }
        }
    }

    /// The glass's dark layer. A light window has none (GlassGround.darkLayer):
    /// shown there with what is kept, but not to be had, and why under it.
    private var darkLayer: some View {
        let off = !space.windowAppearance.isDark(or: scheme)
        return VStack(alignment: .leading, spacing: 2) {
            amount("circle.bottomhalf.filled", "Glass Dark Layer") {
                TrackSlide(value: Binding(get: { browser.prefs.glassDark }, set: { browser.prefs.glassDark = $0 })) { _ in
                    DarkTrack()
                }
                .accessibilityLabel("Glass Dark Layer")
                .accessibilityHint(off ? Self.darkLayerNeeds : "")
                .disabled(off)
                .help(off ? Self.darkLayerNeeds
                      : "How much black lies on the glass, under the colour: \(Int((browser.prefs.glassDark * 100).rounded()))%")
            }
            if off {
                Text(Self.darkLayerNeeds)
                    .font(.system(size: 12))
                    .foregroundStyle(Palette.muted)
                    .padding(.leading, 26)
                    .accessibilityHidden(true)
            }
        }
    }

    static let darkLayerNeeds = "Only in dark windows"

    /// An amount's row: its symbol, then its track.
    private func amount(_ symbol: String, _ name: String, @ViewBuilder _ control: () -> some View) -> some View {
        HStack(spacing: 10) {
            Image(systemName: symbol)
                .font(.system(size: 12))
                .foregroundStyle(Palette.muted)
                .frame(width: 16)
                .help(name)
                .accessibilityHidden(true)
            control()
        }
    }

    /// Any colour at all for the chosen point, in the Mac's colour well: a
    /// dot of the chips' size, a wheel of hues round the point's colour,
    /// that takes the click. With no colour yet it puts the first point
    /// down. It shows the colour as picked; the window wears it held to
    /// the wash's band (OKLab.held).
    private func well(_ colours: [String]) -> some View {
        let at = min(max(selected, 0), max(colours.count - 1, 0))
        let current = colours.indices.contains(at) ? colours[at] : nil
        return Hovered { hovering in
            ZStack {
                Circle().fill(AngularGradient(colors: Self.wheel, center: .center))
                if let current { Circle().fill(colour(current)).padding(4) }
                ColorPicker("Any Colour", selection: Binding(
                    get: { current.map(colour) ?? colour(SpaceGradient.swatches[7].hex) },
                    set: { picked in
                        var changed = space.fieldColours
                        if changed.indices.contains(at) { changed[at] = picked.hex } else { changed.append(picked.hex) }
                        atOnce { browser.setSpacePoints(id, to: changed) }
                    }), supportsOpacity: false)
                    .labelsHidden()
                    // Not seen, still clicked: the dot under it is what shows.
                    .opacity(0.02)
                    .frame(width: ColourSwatches.dot, height: ColourSwatches.dot)
                    .clipShape(Circle())
            }
            .frame(width: ColourSwatches.dot, height: ColourSwatches.dot)
            .padding(3)
            .overlay(Circle().strokeBorder(hovering ? Palette.ring : .clear, lineWidth: 1.5).allowsHitTesting(false))
        }
        .help("Any colour for the chosen point")
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Any colour")
    }

    /// The well's wheel: the hues round, back to where they start.
    private static let wheel: [Color] = stride(from: 0.0, through: 360, by: 30).map { hue in
        let (r, g, b) = OKLab(lightness: 0.72, chroma: 0.14, hue: hue).srgb
        return Color(.sRGB, red: r, green: g, blue: b)
    }

    /// The dial, from the faintest wash to most of the colour on the
    /// chrome, for the colour and the gradient alike. With no colour there
    /// is nothing to strengthen: shown, but not to be had. The window
    /// follows the knob as it goes, and a knob let go near one of the steps
    /// it had (Subtle, Rich, Vivid) lands on it, so each is still to be had
    /// exactly.
    private var strengthControl: some View {
        let off = choice == .none
        let strength = space.washStrength
        return TrackSlide(value: Binding(get: { strength.level },
                                         set: { level in
                                             browser.setSpaceStrength(id, to: SpaceStrength(snapping: level), writes: !pulling)
                                         }),
                          editing: { held in
                              pulling = held
                              if !held { browser.writeSpaces() }
                          },
                          spoken: { SpaceStrength(snapping: $0).name },
                          felt: SpaceStrength.felt) { _ in
            StrengthTrack(look: space.look).equatable()
        }
        .accessibilityLabel("Strength")
        .disabled(off)
        .help(off ? "Choose a colour or a gradient first" : "How strongly the space's colour shows: \(strength.name)")
    }

    /// The grain, from none to coarse, the pad above showing it as it
    /// goes. Let go near the grain a gradient's switch turned on, it lands
    /// there, the grain there always was.
    private var grainControl: some View {
        let off = choice == .none
        let grain = space.washGrain
        return TrackSlide(value: Binding(get: { grain },
                                         set: { amount in
                                             let near = abs(amount - SpaceGrain.legacy) <= SpaceStrength.snap
                                             browser.setSpaceGrain(id, to: near ? SpaceGrain.legacy : amount, writes: !pulling)
                                         }),
                          editing: { held in
                              pulling = held
                              if !held { browser.writeSpaces() }
                          },
                          spoken: Self.grainName) { lit in
            GrainTrack(lit: lit)
        }
        .accessibilityLabel("Grain")
        .disabled(off)
        .help(off ? "Choose a colour or a gradient first" : "How much grain lies over the space's colour: \(Self.grainName(grain))")
    }

    /// What the grain is called: none, the old switch's grain, or how much.
    static func grainName(_ amount: Double) -> String {
        if amount <= 0 { return "None" }
        if amount == SpaceGrain.legacy { return "Fine" }
        return "\(Int((amount * 100).rounded()))%"
    }

    private func round(_ symbol: String, _ name: String, enabled: Bool = true, _ run: @escaping () -> Void) -> some View {
        // At rest the grey a button lies on, a step darker under the
        // pointer: it was drawn in the hover's grey whether pointed at or not.
        Hovered { hovering in
            Button(action: run) {
                Image(systemName: symbol)
                    .font(.system(size: 9, weight: .bold))
                    .foregroundStyle(hovering && enabled ? Palette.ink : Palette.muted)
                    .frame(width: ColourSwatches.dot, height: ColourSwatches.dot)
                    .background(Circle().fill(hovering && enabled ? Palette.fillHover : Palette.fill))
                    .padding(3)
                    .contentShape(Circle())
            }
            .buttonStyle(Gives(to: 0.9))
        }
        .opacity(enabled ? 1 : 0.4)
        .disabled(!enabled)
        .help(name)
        .accessibilityLabel(name)
    }

    private func colour(_ hex: String) -> Color {
        guard let lab = OKLab(hex: hex) else { return .gray }
        let (r, g, b) = lab.srgb
        return Color(.sRGB, red: r, green: g, blue: b)
    }
}

/// The ready-made looks as round chips, six to a row (SpaceLookPicker.chips).
/// Drawn again only when the look chosen changes: a drag on the pad or on
/// an amount steps past it.
struct LookChips: View, Equatable {
    let choice: SpaceLookChoice
    /// Spread across the room there is, so a row ends where the amounts'
    /// tracks end (Settings); close together otherwise.
    var spread = false
    let choose: (SpaceLookChoice) -> Void

    static func == (a: LookChips, b: LookChips) -> Bool { a.choice == b.choice && a.spread == b.spread }

    var body: some View {
        let rows = stride(from: 0, to: SpaceLookPicker.looks.count, by: SpaceLookPicker.chipsAcross).map {
            Array(SpaceLookPicker.looks[$0..<min($0 + SpaceLookPicker.chipsAcross, SpaceLookPicker.looks.count)])
        }
        return VStack(alignment: .leading, spacing: 4) {
            ForEach(rows, id: \.self) { row in
                HStack(spacing: 4) {
                    ForEach(Array(row.enumerated()), id: \.element) { at, look in
                        if spread, at > 0 { Spacer(minLength: 0) }
                        chip(look)
                    }
                }
                .frame(maxWidth: spread ? .infinity : nil, alignment: .leading)
            }
        }
    }

    private func chip(_ look: SpaceLookChoice) -> some View {
        let name: String
        switch look {
        case .preset(let at): name = SpaceGradient.presets[at].name
        case .colour(let at): name = Spaces.colourNames[at]
        default: name = "No Colour"
        }
        return ColourSwatches.swatch(selected: choice == look, name: name, action: { choose(look) }) {
            switch look {
            case .preset(let at):
                Circle().fill(LinearGradient(stops: SpaceGradient.presets[at].gradient.stops(count: 8),
                                             startPoint: .topLeading, endPoint: .bottomTrailing))
            case .colour(let at):
                Circle().fill(Spaces.colours[at])
            default:
                ZStack {
                    Circle().strokeBorder(Palette.faint, lineWidth: 1)
                    Rectangle().fill(Palette.faint).frame(width: 1, height: ColourSwatches.dot - 4)
                        .rotationEffect(.degrees(45))
                }
            }
        }
    }
}

/// The glass's transparency track: the ground's grey thinning out to
/// nothing as the glass clears.
struct GlassTrack: View {
    let lit: CGFloat

    var body: some View {
        ZStack(alignment: .leading) {
            Palette.fill
            Palette.faint.mask(alignment: .leading) { Rectangle().frame(width: lit) }
        }
    }
}

/// The glass's dark layer: the bare track darkening to black, whole along
/// its length as the strength's is, so it says what pulling it does.
struct DarkTrack: View {
    var body: some View {
        ZStack {
            Palette.fill
            LinearGradient(colors: [.clear, .black], startPoint: .leading, endPoint: .trailing)
        }
    }
}

/// The glass's tint as GlassGround lays it, for the picker's preview: the
/// colour or gradient, toned at the strength, at what Transparency leaves.
struct PickerGlassTint: View {
    let look: SpaceLook?
    let clear: Double
    @Environment(\.washStrength) private var strength
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let dark = scheme == .dark
        Group {
            switch look {
            case .colour(let colour)?:
                Spaces.toned(colour, strength, dark: dark)
            case .own(let lab)?:
                Spaces.toned(lab, strength, dark: dark)
            case .gradient(let gradient)?:
                let ends = gradient.points(frame: CGRect(x: 0, y: 0, width: 1, height: 1), room: .zero)
                LinearGradient(stops: gradient.stops(strength: strength, dark: dark), startPoint: ends.start, endPoint: ends.end)
            case nil:
                Color.clear
            }
        }
        .opacity((1 - clear) * GlassGround.mostTint)
    }
}

/// The picker, shown by the space's icon where its menu was opened.
@MainActor
enum SpaceLookPopover {
    private final class Watch: NSObject, NSPopoverDelegate {
        var keys: Any?
        func popoverDidClose(_ notification: Notification) {
            if let keys { NSEvent.removeMonitor(keys) }
            keys = nil
            SpaceLookPopover.shown = nil
        }
    }

    fileprivate static var shown: NSPopover?
    private static let watch = Watch()
    /// Where the space's menu was last opened, on screen: the icon.
    static var anchor: NSPoint?

    static func show(for browser: Browser) {
        // A probe's window is never shown (Tests/space_gradient.py chooses
        // through the bench), and a popover is a window.
        guard ProcessInfo.processInfo.environment["SEARCH_PROBE"] == nil,
              let window = browser.window, window.isVisible, let content = window.contentView else { return }
        shown?.close()
        let space = browser.space
        let before = (colour: space.colour, gradient: space.gradient, own: space.own == nil ? nil : space.ownColour,
                      strength: space.washStrength, grain: space.grain, appearance: space.appearance)
        let host = NSHostingController(rootView: SpaceLookPicker(browser: browser, id: space.id))
        host.sizingOptions = .preferredContentSize
        let popover = NSPopover()
        popover.contentViewController = host
        popover.behavior = .transient
        popover.delegate = watch
        shown = popover
        // Escape puts back what the space had; a click elsewhere keeps it.
        watch.keys = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak browser, weak popover] event in
            guard event.keyCode == 53, let popover, event.window === popover.contentViewController?.view.window else { return event }
            browser?.restoreLook(space.id, colour: before.colour, gradient: before.gradient, own: before.own, strength: before.strength,
                                 grain: before.grain, appearance: before.appearance)
            popover.close()
            return nil
        }

        let flipped = content.isFlipped
        var spot: NSRect
        if let anchor {
            let point = content.convert(window.convertPoint(fromScreen: anchor), from: nil)
            spot = NSRect(x: point.x - 1, y: point.y - 1, width: 2, height: 2)
        } else {
            let bounds = content.bounds
            spot = NSRect(x: bounds.minX + 24, y: flipped ? bounds.maxY - 24 : bounds.minY + 24, width: 1, height: 1)
        }
        if !content.bounds.contains(spot.origin) { spot.origin = NSPoint(x: content.bounds.midX, y: content.bounds.midY) }
        let edge: NSRectEdge = browser.sidebar
            ? (browser.prefs.sidePosition == .right ? .minX : .maxX)
            : (flipped ? .maxY : .minY)
        popover.show(relativeTo: spot, of: content, preferredEdge: edge)
    }
}
