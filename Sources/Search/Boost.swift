import Foundation

// Boost: a site made yours, as Arc's Boosts are. Its colours taken toward
// one you pick on a pad, the site dark, its text in another face, size or
// case, the things you hid from it (Curtain), and CSS of your own for
// anything more. Lun never runs script you write into a page.
//
// The colour is Zen browser's recolouring (BoostTint.swift, ported under
// the MPL), done by a script of Lun's own on every colour the page's rules
// and elements give (BoostColours.swift). Dark is Darken This Site (Dusk),
// on for the site whatever Settings say. Font, size, case and your CSS are
// one stylesheet (SiteStyles).
//
// Kept by site (no www.) in boosts.json, beside hidden.json. What was in
// styles.json before Boost is the site's own CSS here. A file from the
// first Boost (a tint by name, brightness and contrast as filters, five
// faces, size in steps) still opens: its tint becomes a colour on the pad,
// its faces and size carry over, its filters go.

struct Boost: Codable, Equatable {
    /// What you called it; empty, the site's own name (`title(for:)`).
    var name: String = ""
    /// The colour the site is taken toward; nil, the site's own colours.
    var colour: Tint?
    /// The site darkened by Darken This Site, whatever Settings say.
    var dark = false
    /// Kept, but not worn: the site as its makers made it, hidden things
    /// and all, until it is turned on again.
    var off = false
    var font: Face = .site
    /// The size of the site's text, in per cent.
    var size: Int = 100
    var textCase: TextCase = .none
    /// Your own CSS, after everything else.
    var css: String = ""

    init(name: String = "", colour: Tint? = nil, dark: Bool = false, off: Bool = false, font: Face = .site,
         size: Int = 100, textCase: TextCase = .none, css: String = "") {
        self.name = name
        self.colour = colour
        self.dark = dark
        self.off = off
        self.font = font
        self.size = size
        self.textCase = textCase
        self.css = css
    }

    private enum CodingKeys: String, CodingKey {
        case name, colour, dark, off, font, size = "textSize", textCase = "case", css
        // The first Boost's.
        case tint, steps = "size"
    }

    /// Every key optional, and a value from a later Lun read as none: a
    /// file written by another version still opens.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        name = (try? c.decodeIfPresent(String.self, forKey: .name)) ?? ""
        colour = (try? c.decodeIfPresent(Tint.self, forKey: .colour)) ?? nil
        if colour == nil, let named = try? c.decodeIfPresent(String.self, forKey: .tint) {
            colour = Tint.named(named)
        }
        dark = (try? c.decodeIfPresent(Bool.self, forKey: .dark)) ?? false
        off = (try? c.decodeIfPresent(Bool.self, forKey: .off)) ?? false
        font = (try? c.decodeIfPresent(Face.self, forKey: .font)) ?? .site
        if let size = try? c.decodeIfPresent(Int.self, forKey: .size) {
            self.size = size
        } else if let steps = try? c.decodeIfPresent(Int.self, forKey: .steps) {
            // Steps of ten per cent from the site's own.
            size = 100 + steps * 10
        }
        textCase = (try? c.decodeIfPresent(TextCase.self, forKey: .textCase)) ?? TextCase.none
        css = (try? c.decodeIfPresent(String.self, forKey: .css)) ?? ""
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        if !name.isEmpty { try c.encode(name, forKey: .name) }
        try c.encodeIfPresent(colour, forKey: .colour)
        if dark { try c.encode(dark, forKey: .dark) }
        if off { try c.encode(off, forKey: .off) }
        if font != .site { try c.encode(font, forKey: .font) }
        if size != 100 { try c.encode(size, forKey: .size) }
        if textCase != .none { try c.encode(textCase, forKey: .textCase) }
        if !css.isEmpty { try c.encode(css, forKey: .css) }
    }

    /// Nothing changed from the site as it is. A name alone changes
    /// nothing; off does, as it puts back what is hidden on the site.
    var isEmpty: Bool {
        var bare = kept
        bare.name = ""
        return bare == Boost()
    }

    /// As it is to be kept: every amount inside what can be chosen, a size
    /// within a hair of the site's own the site's own, and CSS of only
    /// whitespace no CSS.
    var kept: Boost {
        var boost = self
        boost.colour = colour?.kept
        boost.size = min(max(boost.size, Self.sizes.lowerBound), Self.sizes.upperBound)
        if boost.css.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { boost.css = "" }
        boost.name = String(boost.name.trimmingCharacters(in: .whitespacesAndNewlines).prefix(60))
        return boost
    }

    /// Worn on the page: nothing while it is off.
    var worn: Boost { off ? Boost() : kept }

    /// The name the header shows: yours, or the site's, as a word.
    func title(for host: String) -> String {
        name.isEmpty ? Self.siteName(host) : name
    }

    /// `news.example.co.uk` is “Example”: the part people say.
    static func siteName(_ host: String) -> String {
        let parts = host.split(separator: ".").map(String.init)
        let common: Set<String> = ["co", "com", "org", "net", "gov", "ac", "edu"]
        var core = parts.dropLast().last ?? parts.first ?? host
        if parts.count >= 3, common.contains(core) { core = parts[parts.count - 3] }
        guard let first = core.first else { return host }
        return first.uppercased() + core.dropFirst()
    }

    // MARK: - what can be chosen

    /// The faces of the grid, all of them the Mac's own and installed with
    /// it, so nothing is fetched: not the ones macOS downloads when first
    /// asked for (Seravek, Iowan Old Style, Athelas). Four rows of five:
    /// sans, then serif, then the rest.
    enum Face: String, Codable, CaseIterable, Identifiable {
        case site
        case system, helvetica, avenir, futura, gill
        case rounded, verdana, optima, serif, georgia
        case charter, hoefler, baskerville, palatino, didot
        case mono, typewriter, rockwell, chalkboard, snell
        var id: String { rawValue }

        /// The grid's faces, without the site's own.
        static var tiles: [Face] { allCases.filter { $0 != .site } }

        /// What the tile is called, and what the font is.
        var title: String {
            switch self {
            case .site: return "Site's own"
            case .system: return "System"
            case .helvetica: return "Helvetica Neue"
            case .avenir: return "Avenir Next"
            case .futura: return "Futura"
            case .gill: return "Gill Sans"
            case .rounded: return "SF Rounded"
            case .verdana: return "Verdana"
            case .optima: return "Optima"
            case .serif: return "New York"
            case .georgia: return "Georgia"
            case .charter: return "Charter"
            case .hoefler: return "Hoefler Text"
            case .baskerville: return "Baskerville"
            case .palatino: return "Palatino"
            case .didot: return "Didot"
            case .mono: return "SF Mono"
            case .typewriter: return "American Typewriter"
            case .rockwell: return "Rockwell"
            case .chalkboard: return "Chalkboard SE"
            case .snell: return "Snell Roundhand"
            }
        }

        /// The face by its CSS name, and the kind it is after it, so a Mac
        /// without one still shows its kind.
        var stack: String? {
            switch self {
            case .site: return nil
            case .system: return "-apple-system, BlinkMacSystemFont, \"Helvetica Neue\", sans-serif"
            case .rounded: return "ui-rounded, \"SF Pro Rounded\", -apple-system, sans-serif"
            case .serif: return "ui-serif, \"New York\", Georgia, serif"
            case .mono: return "ui-monospace, \"SF Mono\", Menlo, monospace"
            case .typewriter, .rockwell: return "\"\(title)\", serif"
            case .chalkboard, .snell: return "\"\(title)\", cursive"
            case .georgia, .charter, .hoefler, .baskerville, .palatino, .didot: return "\"\(title)\", serif"
            case .helvetica, .avenir, .futura, .gill, .verdana, .optima: return "\"\(title)\", sans-serif"
            }
        }

        /// The font family the tile draws itself in; nil, the system's,
        /// named by its design rather than its family.
        var family: String? {
            switch self {
            case .site, .system, .rounded, .serif, .mono: return nil
            default: return title
            }
        }
    }

    /// What Size steps through, as Zen's does: larger and larger, then a
    /// little smaller, then the site's own.
    static let sizeSteps = [100, 110, 125, 150, 90]
    static let sizes: ClosedRange<Int> = 80...160

    /// The size after `size`, from wherever it is.
    static func nextSize(after size: Int) -> Int {
        if let at = sizeSteps.firstIndex(of: size) { return sizeSteps[(at + 1) % sizeSteps.count] }
        return sizeSteps.first { $0 > size } ?? 90
    }

    /// The case text is shown in; none, as the site wrote it.
    enum TextCase: String, Codable, CaseIterable {
        case none, upper = "uppercase", lower = "lowercase", title = "capitalize"

        /// The toggle's order, Zen's: upper, lower, title, as written.
        var next: TextCase {
            switch self {
            case .none: return .upper
            case .upper: return .lower
            case .lower: return .title
            case .title: return .none
            }
        }

        /// What the toggle says.
        var mark: String {
            switch self {
            case .none: return "Aa"
            case .upper: return "AA"
            case .lower: return "aa"
            case .title: return "Aa Aa"
            }
        }

        var title: String {
            switch self {
            case .none: return "As written"
            case .upper: return "Capitals"
            case .lower: return "Small letters"
            case .title: return "Title Case"
            }
        }
    }

    // MARK: - the stylesheet

    /// What a site's own face and case are left on: icon fonts (named by
    /// their classes, or an <i>), drawings, maths and code. Only not
    /// forced; each still inherits the new face unless the site set its own
    /// on it, so a class that merely looks like an icon's costs nothing.
    static let spared = [
        "i", "svg", "svg *", "math", "math *", "code", "code *", "kbd", "samp", "pre", "pre *",
        "[class*=\"icon\" i]", "[class*=\"glyph\" i]", "[class*=\"symbol\" i]", "[class*=\"material\" i]",
        "[class^=\"fa\" i]", "[class*=\" fa\" i]", "[data-icon]", "[aria-hidden=\"true\"]",
    ].joined(separator: ", ")

    static func fontCSS(_ face: Face) -> String? { face.stack.map(fontCSS(stack:)) }

    static func fontCSS(stack: String) -> String {
        "body, body :not(\(spared)) { font-family: \(stack) !important; }"
    }

    /// Case is inherited, unlike a face an icon sets for itself, so what
    /// is spared is set back: an icon font's ligature ("home") in capitals
    /// is no icon.
    static func caseCSS(_ textCase: TextCase) -> String? {
        guard textCase != .none else { return nil }
        return "body, body :not(\(spared)) { text-transform: \(textCase.rawValue) !important; } "
            + ":is(\(spared)) { text-transform: none !important; }"
    }

    /// The blocks text is read in, larger or smaller, the outermost of them
    /// only so a list in a list isn't grown twice. `zoom` scales whatever
    /// size the site gave each, in pixels or not.
    static let blocks = "p, li, dt, dd, blockquote, figcaption, td, th, h1, h2, h3, h4, h5, h6"

    static func sizeCSS(_ size: Int) -> String? {
        guard size != 100 else { return nil }
        return ":is(\(blocks)):not(:is(\(blocks)) *) { zoom: \(amount(Double(size) / 100)) !important; }"
    }

    /// 1.1, not 1.1000000000000001.
    static func amount(_ value: Double) -> String {
        let rounded = (value * 100).rounded() / 100
        return rounded == rounded.rounded() ? String(Int(rounded)) : String(rounded)
    }

    /// The controls' rules, without your own CSS. The colour and dark are
    /// scripts' (BoostColours, Dusk), not rules.
    var generated: String {
        let boost = worn
        return [Self.fontCSS(boost.font), Self.caseCSS(boost.textCase), Self.sizeCSS(boost.size)]
            .compactMap { $0 }
            .joined(separator: "\n")
    }

    /// Everything the page wears as CSS: the controls, then your CSS, which
    /// comes last so it wins. Nothing while it is off.
    var sheet: String {
        let own = worn.css
        let made = generated
        if made.isEmpty { return own }
        if own.isEmpty { return made }
        return made + "\n" + own
    }
}

/// The pad's colour: where its two dots are, and how bright. The big dot's
/// way round the pad is the hue and its distance out how much colour; the
/// small dark one's distance out is how strongly the site is taken toward
/// it (Zen's contrast) and its way round the hue the dark parts are taken
/// toward, as a turn from the big dot's (Zen's second dot). Zen's maths
/// (BoostTint.swift) does the rest.
struct Tint: Codable, Equatable {
    /// Degrees, clockwise from the top, as the pad has them (ColourField).
    var hue: Double
    /// 0 to 1: the big dot's distance out.
    var saturation: Double
    /// 0 to 1: how light the colour is.
    var brightness: Double
    /// 0 to 1: the small dot's distance out.
    var contrast: Double
    /// Degrees from the big dot's hue to the small dot's.
    var turn: Double

    /// A first colour, where a first press on the pad lands it.
    static func starting(hue: Double, saturation: Double) -> Tint {
        Tint(hue: hue, saturation: saturation, brightness: 0.55, contrast: 0.5, turn: 30)
    }

    /// The first Boost's tints, by name, as the space colour with that name.
    static func named(_ name: String) -> Tint? {
        guard let hex = SpaceGradient.swatches.first(where: { $0.name == name })?.hex,
              let lab = OKLab(hex: hex) else { return nil }
        let hue = atan2(lab.b, lab.a) * 180 / .pi
        return Tint(hue: hue < 0 ? hue + 360 : hue, saturation: 0.7, brightness: 0.55, contrast: 0.45, turn: 0)
    }

    var kept: Tint {
        func unit(_ v: Double) -> Double { v.isFinite ? min(max(v, 0), 1) : 0.5 }
        func round(_ v: Double) -> Double {
            guard v.isFinite else { return 0 }
            let r = v.truncatingRemainder(dividingBy: 360)
            return r < 0 ? r + 360 : r
        }
        return Tint(hue: round(hue), saturation: unit(saturation), brightness: unit(brightness),
                    contrast: unit(contrast), turn: round(turn))
    }

    /// How light the colour is, in Oklab: Zen's 0.1 to 1.
    var lightness: Double { 0.1 + 0.9 * kept.brightness }

    /// The big dot's colour: the one light parts are taken toward.
    var light: OKLab {
        let t = kept
        return OKLab(lightness: lightness, chroma: t.saturation * ColourField.rim(lightness: lightness, hue: t.hue), hue: t.hue)
    }

    /// The small dot's colour as the pad draws it: the dark parts' hue, dark.
    var darkDot: OKLab {
        let t = kept
        let hue = t.hue + t.turn
        return OKLab(lightness: 0.32, chroma: max(0.03, t.saturation * ColourField.rim(lightness: 0.32, hue: hue)), hue: hue)
    }

    /// Zen's two accents: the light one, and the dark one turned from it.
    var accents: (dark: ZenTint.Accent, light: ZenTint.Accent) {
        let (r, g, b) = light.srgb
        func byte(_ c: Double) -> UInt8 { UInt8(min(max((c * 255).rounded(), 0), 255)) }
        let strength = UInt8(min(max((kept.contrast * 255).rounded(), 0), 255))
        let light = ZenTint.accent(red: byte(r), green: byte(g), blue: byte(b), strength: strength)
        // The pad's degrees are Oklab's hue (ColourField), so the small
        // dot's turn is Zen's rotation as it is.
        return (ZenTint.rotate(light, by: ZenTint.Number(kept.turn)), light)
    }

    /// Any colour as this takes it, for a preview: `#rrggbb`.
    func recolour(_ hex: String) -> String {
        guard let lab = OKLab(hex: hex) else { return hex }
        let (r, g, b) = lab.srgb
        func byte(_ c: Double) -> UInt8 { UInt8(min(max((c * 255).rounded(), 0), 255)) }
        let (dark, light) = accents
        let out = ZenTint.filter(red: byte(r), green: byte(g), blue: byte(b), alpha: 255, dark: dark, light: light)
        return String(format: "#%02x%02x%02x", out.0, out.1, out.2)
    }

    /// The two accents as the page script's filter takes them
    /// (ZenTint.script).
    var accentNumbers: [String: Any] {
        let (dark, light) = accents
        func three(_ a: ZenTint.Accent) -> [Double] { [Double(a.L), Double(a.a), Double(a.b)] }
        return ["dark": three(dark), "light": three(light), "strength": Double((dark.strength * 255).rounded() / 255)]
    }

    /// The page's root properties that recolour it (BoostColours).
    var properties: String {
        let (dark, light) = accents
        return ZenTint.properties(dark: dark, light: light, prefix: BoostColours.prefix)
    }
}
