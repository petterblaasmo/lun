import Foundation

// Boost: a site made yours, as Arc's Boosts are. A colour over it, its
// brightness and contrast, its text in another face or size, the things
// you hid from it (Curtain), and CSS of your own for anything more. All of
// it CSS, put on every page of the site before it draws (SiteStyles); Lun
// never runs script you write into a page.
//
// Kept by site (no www.) in boosts.json, beside hidden.json. What was in
// styles.json before Boost is the site's own CSS here.

struct Boost: Codable, Equatable {
    /// One of `tints`, by name; nil, the site's own colours.
    var tint: String?
    /// 1 is the site as it is; `levels` is how far either way.
    var brightness: Double = 1
    var contrast: Double = 1
    var font: Face = .site
    /// Steps of `sizeStep` from the site's own text size.
    var size: Int = 0
    /// Your own CSS, after everything else.
    var css: String = ""

    init(tint: String? = nil, brightness: Double = 1, contrast: Double = 1, font: Face = .site, size: Int = 0, css: String = "") {
        self.tint = tint
        self.brightness = brightness
        self.contrast = contrast
        self.font = font
        self.size = size
        self.css = css
    }

    /// Every key optional, and a face from a later Lun read as the site's
    /// own: a file written by another version still opens.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        tint = try c.decodeIfPresent(String.self, forKey: .tint)
        brightness = try c.decodeIfPresent(Double.self, forKey: .brightness) ?? 1
        contrast = try c.decodeIfPresent(Double.self, forKey: .contrast) ?? 1
        font = (try? c.decodeIfPresent(Face.self, forKey: .font)) ?? .site
        size = try c.decodeIfPresent(Int.self, forKey: .size) ?? 0
        css = try c.decodeIfPresent(String.self, forKey: .css) ?? ""
    }

    /// Nothing changed from the site as it is.
    var isEmpty: Bool { kept == Boost() }

    /// As it is to be kept: an amount within a hair of none is none (a
    /// slider let go near its middle), a tint Lun no longer offers is gone,
    /// and CSS of only whitespace is no CSS.
    var kept: Boost {
        var boost = self
        if abs(boost.brightness - 1) < Self.snap { boost.brightness = 1 }
        if abs(boost.contrast - 1) < Self.snap { boost.contrast = 1 }
        boost.brightness = min(max(boost.brightness, Self.levels.lowerBound), Self.levels.upperBound)
        boost.contrast = min(max(boost.contrast, Self.levels.lowerBound), Self.levels.upperBound)
        if let tint = boost.tint, Self.swatch(tint) == nil { boost.tint = nil }
        boost.size = min(max(boost.size, Self.sizes.lowerBound), Self.sizes.upperBound)
        if boost.css.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { boost.css = "" }
        return boost
    }

    // MARK: - what can be chosen

    /// Eight of the space colours' hues (SpaceGradient.swatches), so a
    /// site's colour is one of Lun's own.
    static let tints = ["Red", "Amber", "Lime", "Teal", "Blue", "Indigo", "Violet", "Pink"]

    /// A tint's swatch as the panel draws it: the space colour itself.
    static func swatch(_ name: String) -> String? {
        guard tints.contains(name) else { return nil }
        return SpaceGradient.swatches.first { $0.name == name }?.hex
    }

    /// What the page is multiplied by: the swatch's hue, pale. White
    /// becomes the tint, black stays black, so text keeps its contrast; a
    /// dark page darkens by a few per cent at most.
    static func wash(_ name: String) -> String? {
        guard let hex = swatch(name), let lab = OKLab(hex: hex) else { return nil }
        let hue = atan2(lab.b, lab.a) * 180 / .pi
        return OKLab(lightness: 0.95, chroma: 0.045, hue: hue).hex
    }

    /// How far brightness and contrast go either way.
    static let levels: ClosedRange<Double> = 0.6...1.4
    static let snap = 0.03

    enum Face: String, Codable, CaseIterable, Identifiable {
        case site, system, serif, rounded, mono
        var id: String { rawValue }

        var title: String {
            switch self {
            case .site: return "Site's own"
            case .system: return "System"
            case .serif: return "Serif"
            case .rounded: return "Rounded"
            case .mono: return "Mono"
            }
        }

        /// The faces the Mac has, by their CSS names, with a fallback each.
        var stack: String? {
            switch self {
            case .site: return nil
            case .system: return "-apple-system, BlinkMacSystemFont, \"Helvetica Neue\", sans-serif"
            case .serif: return "ui-serif, \"New York\", Georgia, serif"
            case .rounded: return "ui-rounded, \"SF Pro Rounded\", -apple-system, sans-serif"
            case .mono: return "ui-monospace, \"SF Mono\", Menlo, monospace"
            }
        }
    }

    /// Text size, in steps of ten per cent: 80% to 140%.
    static let sizes: ClosedRange<Int> = -2...4
    static let sizeStep = 10
    static func percent(_ size: Int) -> Int { 100 + size * sizeStep }

    // MARK: - the stylesheet

    /// One layer over the page, never in its layout: fixed to the window,
    /// clicks and scrolling go through it. Pseudo-elements of the root, so
    /// nothing is added to the page but the sheet, and nothing the site
    /// lays out (a fixed header, a sticky bar, a video) moves or is cut.
    private static func layer(_ rest: String) -> String {
        "content: \"\" !important; display: block !important; position: fixed !important; inset: 0 !important; "
            + "z-index: 2147483647 !important; pointer-events: none !important; " + rest
    }

    /// The colour: the page multiplied by a pale tint, in a layer over it.
    /// Not a filter on html, which is where Darken This Site puts its own
    /// (Dusk): one would take the other's place, and a dark page could not
    /// be tinted or brightened.
    static func tintCSS(_ name: String?) -> String? {
        guard let name, let wash = wash(name) else { return nil }
        return "html::after { " + layer("background: \(wash) !important; mix-blend-mode: multiply !important; }")
    }

    /// Brightness and contrast: the page seen through a filter, from a
    /// layer over it (backdrop-filter), for the same reason.
    static func lightCSS(brightness: Double, contrast: Double) -> String? {
        var filters: [String] = []
        if brightness != 1 { filters.append("brightness(\(amount(brightness)))") }
        if contrast != 1 { filters.append("contrast(\(amount(contrast)))") }
        guard !filters.isEmpty else { return nil }
        let filter = filters.joined(separator: " ")
        return "html::before { " + layer("background: transparent !important; -webkit-backdrop-filter: \(filter) !important; backdrop-filter: \(filter) !important; }")
    }

    /// What a site's own face is left on: icon fonts (named by their
    /// classes, or an <i>), drawings, maths and code. Only not forced;
    /// each still inherits the new face unless the site set its own on it,
    /// so a class that merely looks like an icon's costs nothing.
    static let spared = [
        "i", "svg", "svg *", "math", "math *", "code", "code *", "kbd", "samp", "pre", "pre *",
        "[class*=\"icon\" i]", "[class*=\"glyph\" i]", "[class*=\"symbol\" i]", "[class*=\"material\" i]",
        "[class^=\"fa\" i]", "[class*=\" fa\" i]", "[data-icon]", "[aria-hidden=\"true\"]",
    ].joined(separator: ", ")

    static func fontCSS(_ face: Face) -> String? {
        guard let stack = face.stack else { return nil }
        return "body, body :not(\(spared)) { font-family: \(stack) !important; }"
    }

    /// The blocks text is read in, larger or smaller, the outermost of them
    /// only so a list in a list isn't grown twice. `zoom` scales whatever
    /// size the site gave each, in pixels or not.
    static let blocks = "p, li, dt, dd, blockquote, figcaption, td, th, h1, h2, h3, h4, h5, h6"

    static func sizeCSS(_ size: Int) -> String? {
        guard size != 0 else { return nil }
        return ":is(\(blocks)):not(:is(\(blocks)) *) { zoom: \(amount(Double(percent(size)) / 100)) !important; }"
    }

    /// 1.1, not 1.1000000000000001.
    private static func amount(_ value: Double) -> String {
        let rounded = (value * 100).rounded() / 100
        return rounded == rounded.rounded() ? String(Int(rounded)) : String(rounded)
    }

    /// The controls' rules, without your own CSS.
    var generated: String {
        let boost = kept
        return [Self.tintCSS(boost.tint), Self.lightCSS(brightness: boost.brightness, contrast: boost.contrast),
                Self.fontCSS(boost.font), Self.sizeCSS(boost.size)]
            .compactMap { $0 }
            .joined(separator: "\n")
    }

    /// Everything the page wears: the controls, then your CSS, which comes
    /// last so it wins.
    var sheet: String {
        let own = kept.css
        let made = generated
        if made.isEmpty { return own }
        if own.isEmpty { return made }
        return made + "\n" + own
    }
}
