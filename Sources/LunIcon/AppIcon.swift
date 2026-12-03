import Foundation

// Lun's other app icons: the list, the names, and where the choice is kept.
//
// The app and its Dock tile plug-in both link this module, so the plug-in
// draws exactly what the app put in the Dock, from the same code. Nothing
// here knows about the app's settings or windows: the app hands in what it
// chose, and the plug-in reads it back from the app's defaults.

/// One of the icons Lun can wear in the Dock. The raw values are the
/// gallery's ids (Icon/alternates/gallery.html), and are what is kept.
public enum AppIcon: String, CaseIterable, Identifiable, Sendable {
    // Colours
    case papir, blekk, fjord, mose, tytte, multe, lyng, sno, kanari
    // Themes
    case nordlys, midnattssol, morketid, romfarge, riso, jul, regnbue
    // Materials
    case glass, alu, keramikk, strikk, bjork, preget, neon, gull, emalje, kritt
    // New forms
    case tegning, barel, lys
    // Pixel
    case piksel, rutepapir, fosfor, lommeregner, perler, kloss, korssting, kveld

    public var id: String { rawValue }

    /// The bundled icon: choosing it hands the Dock back to the system.
    public static let standard = AppIcon.papir

    /// The sections the picker shows them in, in the gallery's order.
    public enum Group: String, CaseIterable, Identifiable, Sendable {
        case colour, theme, material, form, pixel
        public var id: String { rawValue }
        public var title: String {
            switch self {
            case .colour: return "Colours"
            case .theme: return "Themes"
            case .material: return "Materials"
            case .form: return "New forms"
            case .pixel: return "Pixel"
            }
        }
        public var icons: [AppIcon] { AppIcon.allCases.filter { $0.group == self } }
    }

    public var group: Group {
        switch self {
        case .papir, .blekk, .fjord, .mose, .tytte, .multe, .lyng, .sno, .kanari: return .colour
        case .nordlys, .midnattssol, .morketid, .romfarge, .riso, .jul, .regnbue: return .theme
        case .glass, .alu, .keramikk, .strikk, .bjork, .preget, .neon, .gull, .emalje, .kritt: return .material
        case .tegning, .barel, .lys: return .form
        case .piksel, .rutepapir, .fosfor, .lommeregner, .perler, .kloss, .korssting, .kveld: return .pixel
        }
    }

    /// Its proper name, in Norwegian whatever the language around it.
    public var name: String {
        switch self {
        case .papir: return "Papir"
        case .blekk: return "Blekk"
        case .fjord: return "Fjord"
        case .mose: return "Mose"
        case .tytte: return "Tyttebær"
        case .multe: return "Multe"
        case .lyng: return "Lyng"
        case .sno: return "Snø"
        case .kanari: return "Kanari"
        case .nordlys: return "Nordlys"
        case .midnattssol: return "Midnattssol"
        case .morketid: return "Mørketid"
        case .romfarge: return "Romfarge"
        case .riso: return "Riso"
        case .jul: return "Jul"
        case .regnbue: return "Regnbue"
        case .glass: return "Glass"
        case .alu: return "Aluminium"
        case .keramikk: return "Keramikk"
        case .strikk: return "Strikk"
        case .bjork: return "Bjørk"
        case .preget: return "Preget"
        case .neon: return "Neon"
        case .gull: return "Gull"
        case .emalje: return "Emalje"
        case .kritt: return "Kritt"
        case .tegning: return "Arbeidstegning"
        case .barel: return "Bare l"
        case .lys: return "Lys"
        case .piksel: return "Piksel"
        case .rutepapir: return "Rutepapir"
        case .fosfor: return "Fosfor"
        case .lommeregner: return "Lommeregner"
        case .perler: return "Perler"
        case .kloss: return "Kloss"
        case .korssting: return "Korssting"
        case .kveld: return "Kveld"
        }
    }

    /// What the name means, in English, under it.
    public var gloss: String {
        switch self {
        case .papir: return "Paper"
        case .blekk: return "Ink"
        case .fjord: return "Deep water blue"
        case .mose: return "Moss"
        case .tytte: return "Lingonberry"
        case .multe: return "Cloudberry"
        case .lyng: return "Heather"
        case .sno: return "Snow"
        case .kanari: return "Canary"
        case .nordlys: return "Northern lights"
        case .midnattssol: return "Midnight sun"
        case .morketid: return "Polar night"
        case .romfarge: return "Space colour"
        case .riso: return "Risograph print"
        case .jul: return "Christmas"
        case .regnbue: return "Rainbow"
        case .glass: return "Liquid glass"
        case .alu: return "Brushed metal"
        case .keramikk: return "Celadon glaze"
        case .strikk: return "Knitted wool"
        case .bjork: return "Birch bark"
        case .preget: return "Letterpress"
        case .neon: return "Neon tube"
        case .gull: return "Gold foil"
        case .emalje: return "Enamel pin"
        case .kritt: return "Chalkboard"
        case .tegning: return "Blueprint"
        case .barel: return "Just the l"
        case .lys: return "Candle"
        case .piksel: return "Pixel"
        case .rutepapir: return "Graph paper"
        case .fosfor: return "Green phosphor"
        case .lommeregner: return "Calculator LCD"
        case .perler: return "Ironing beads"
        case .kloss: return "Building blocks"
        case .korssting: return "Cross-stitch"
        case .kveld: return "Evening"
        }
    }

    /// Drawn from the window's state rather than once for good.
    public var live: Bool { self == .romfarge }
}

/// The colours Romfarge wears: already mixed by the app, in sRGB, from
/// the first to the last along `angle` (CSS degrees: 0 up, 90 right). The
/// app mixes them in OKLab as the column's wash is mixed; here they are
/// only laid down, close enough together that how they blend doesn't show.
public struct IconWash: Hashable, Sendable {
    public var stops: [RGB]
    public var angle: Double

    public struct RGB: Hashable, Sendable {
        public var r: Double, g: Double, b: Double
        public init(_ r: Double, _ g: Double, _ b: Double) { self.r = r; self.g = g; self.b = b }

        /// "#RRGGBB"; nil for anything else.
        public init?(hex: String) {
            var text = hex.trimmingCharacters(in: .whitespaces)
            if text.hasPrefix("#") { text.removeFirst() }
            guard text.count == 6, let value = UInt32(text, radix: 16) else { return nil }
            self.init(Double((value >> 16) & 0xFF) / 255, Double((value >> 8) & 0xFF) / 255, Double(value & 0xFF) / 255)
        }

        public var hex: String {
            func byte(_ c: Double) -> Int { Int((min(max(c, 0), 1) * 255).rounded()) }
            return String(format: "#%02X%02X%02X", byte(r), byte(g), byte(b))
        }
    }

    public init(stops: [RGB], angle: Double = 135) {
        self.stops = stops
        self.angle = angle
    }

    /// The gallery's first space: what Romfarge wears where there is no
    /// space colour to follow, so it never looks like Papir with grain.
    public static let unset = IconWash(stops: ["#F7C8A8", "#E7C3EE", "#C3D4F7"].compactMap(RGB.init(hex:)))
}

/// Where the choice is kept, for the app to write and the plug-in to read.
public enum AppIconChoice {
    /// The icon's raw value, in the app's own defaults.
    public static let key = "app.icon"
    /// Romfarge's last colours, as "#RRGGBB" strings, and their angle: the
    /// plug-in draws the space the app was last in.
    public static let washKey = "app.icon.wash"
    public static let angleKey = "app.icon.wash.angle"
    /// Posted by the app when it changes, its bundle's path as the object,
    /// so only that copy's plug-in acts on it (a scratch build shares Lun's
    /// identifier). The user info carries the same three values.
    public static let changed = Notification.Name("com.lunbrowser.lun.appIcon")

    /// The choice a set of values says; Papir for anything unreadable.
    public static func read(icon: Any?, wash: Any?, angle: Any?) -> (icon: AppIcon, wash: IconWash?) {
        let chosen = (icon as? String).flatMap(AppIcon.init(rawValue:)) ?? .standard
        let stops = (wash as? [String])?.compactMap(IconWash.RGB.init(hex:)) ?? []
        let turn = (angle as? Double) ?? (angle as? NSNumber)?.doubleValue ?? 135
        return (chosen, stops.count >= 1 ? IconWash(stops: stops, angle: turn) : nil)
    }

    /// The same, as user info or defaults hold it.
    public static func values(_ icon: AppIcon, _ wash: IconWash?) -> [String: Any] {
        var out: [String: Any] = [key: icon.rawValue]
        if let wash {
            out[washKey] = wash.stops.map(\.hex)
            out[angleKey] = wash.angle
        }
        return out
    }
}
