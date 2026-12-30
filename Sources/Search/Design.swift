import SwiftUI
import AppKit

// Lifted from Office Inspiration, with the ground turned white: there the work
// floats on an off-white canvas, here the page *is* the ground and everything
// the browser draws has to get out of its way.
//
// Every colour is a pair — one for a light window, one for a dark — and
// resolves itself against whatever appearance the window has. The window
// takes its appearance from the app, and the app from Settings › Appearance:
// light, dark, or whatever the Mac is doing. Nothing else in the code knows
// which it is.
enum Palette {
    static let ground = Color(nsColor: NS.ground)
    /// What a blank tab and a page of Lun's own lie on, under a hint of the
    /// space's colour (PageGround): the ground's white in a light window,
    /// and in a dark one well under the ground, darker than the column
    /// beside it, so the window reads as a lit frame round a deep page
    /// rather than one grey all over. What is
    /// drawn on it is ink let through (fill, chip, rule), which keeps its
    /// step from whatever it lands on. Never under a web page, whose ground
    /// is its own.
    static let deep = Color(nsColor: NS.deep)
    static let ink = Color(nsColor: NS.ink)             // neutral-900 · neutral-100
    static let muted = Color(nsColor: NS.muted)         // #5A5A5A · #A3A3A3
    static let faint = Color(nsColor: NS.faint)         // neutral-300 · neutral-700
    static let hairline = Color(nsColor: NS.hairline)   // neutral-200 · neutral-800
    static let wash = Color(nsColor: NS.wash)           // the live tab
    static let hover = Color(nsColor: NS.hover)         // the one under the pointer
    /// Around the page's card, with the tabs down the side: the column, the
    /// bookmarks bar and the gaps share it, a touch off the page's white, so
    /// the card reads as one (see CardEdge).
    static let frame = Color(nsColor: NS.frame)
    /// What floats over the page: a card, a list, the address field. The
    /// ground's white in a light window, a step off it in a dark one.
    static let raised = Color(nsColor: NS.raised)
    /// What a group of rows lies on, and a button or a field in one: the ink
    /// itself, a little of it, so a button on a group is a step darker.
    static let fill = Color(nsColor: NS.fill)
    static let fillHover = Color(nsColor: NS.fillHover)
    static let rule = Color(nsColor: NS.rule)
    /// Half a fill: what the pointer is over, where the one picked has the
    /// fill (the address field's rows), so the two aren't taken for each other.
    static let chip = Color(nsColor: NS.chip)
    /// What a chosen part of a picker lies on.
    static let knob = Color(nsColor: NS.knob)
    /// The only two that aren't grey: a connection nobody can read on the
    /// way, and one anybody can (see SiteCard.swift).
    static let safe = Color(nsColor: NS.safe)           // green-700 · green-400
    static let unsafe = Color(nsColor: NS.unsafe)       // amber-700 · amber-400

    // MARK: said once here, where each was written out by hand
    //
    // Each of these was a colour typed at several places, a shade apart
    // from one to the next.

    /// What takes something away for good, in its own words (Remove,
    /// Delete…), and the words of a refusal: the Mac's red, eased to sit
    /// with the greys, and a pair as `safe` and `unsafe` are, since it is
    /// words: deep in a light window, light in a dark one.
    static let danger = Color(nsColor: NS.danger)
    /// Round a field that refused what was typed: the address field, the
    /// launcher, Find with nothing found. The Mac's red all but whole: a
    /// line a point wide wants 3:1 on the field, and at 35% had half that.
    static let dangerRing = Color.red.opacity(0.85)
    /// Ink a step back, between ink and muted: a title at rest that goes
    /// to ink under the pointer or once it is picked (the update's and the
    /// agent's pill, a live folder's item, a page a long swipe offers), and
    /// a small sign drawn in a row's ink (a page of Lun's own by its
    /// symbol, a download's ring).
    static let soft = Color(nsColor: NS.soft)
    /// Round a tab or a pin chosen along with others.
    static let ring = Color(nsColor: NS.ring)
    /// The outline of where what is being dragged would land.
    static let drop = Color(nsColor: NS.drop)
    /// A switch turned off, under the pointer: a step darker than the
    /// `faint` it rests on.
    static let track = Color(nsColor: NS.track)
    /// Under a small sign in a row while the pointer is on it: the speaker,
    /// the camera, the cross on a notice.
    static let touched = Color(nsColor: NS.touched)
    /// The page a long swipe is on, in the list of them.
    static let picked = Color(nsColor: NS.picked)
    /// Round a shortcut's box while it waits for a key.
    static let waiting = Color(nsColor: NS.waiting)
    /// Down the side of a group's icons, from its heading to its last.
    static let bracket = Color(nsColor: NS.bracket)
    /// The part of a small bar that is done, and the rest of its way: with
    /// Increase Contrast halfway between that and the ground, so each end
    /// reads, where the hairline it otherwise is comes too near.
    static let done = Color(nsColor: NS.done)
    static let undone = Color(nsColor: NS.undone)
    /// The number of a tab's key, drawn in its icon's place.
    static let number = Color(nsColor: NS.number)
    /// Where a tab held over a page would stand, as the page is parted for
    /// it: the ground and edge of its place, the edge of the others, and
    /// their names.
    static let placeFill = Color(nsColor: NS.placeFill)
    static let place = Color(nsColor: NS.place)
    static let placeRest = Color(nsColor: NS.placeRest)
    static let placeName = Color(nsColor: NS.placeName)
    static let placeNameRest = Color(nsColor: NS.placeNameRest)
    /// The hairline round what is lifted (Elevation): a card on the column
    /// or a knob, and one that floats.
    static let edgeLift = Color(nsColor: NS.edgeLift)
    static let edgeFloat = Color(nsColor: NS.edgeFloat)
    /// An edge there only with Increase Contrast on: round the tab you're on
    /// where it isn't lifted (LiveGround), and round a page Lun draws itself
    /// (PaneLayers).
    static let edgeMore = Color(nsColor: NS.edgeMore)
    /// The line round the page's card (CardEdge).
    static let cardEdge = Color(nsColor: NS.cardEdge)
    /// What wore the Mac's accent colour, blue on most Macs and Lun's
    /// nowhere else: a page loading, the field with the keys, where a
    /// carried row would land, an agent at work. The space's colour, as
    /// Settings' chosen row wears it; ink a step back where it has none.
    static func accent(_ space: Color?) -> Color { space ?? soft }
    /// How much of that colour glows at the foot of a page with nothing to
    /// show yet (Hearth.swift), where it is strongest. A dark ground
    /// swallows more of a colour, so it takes a little more.
    static let hearth: (light: CGFloat, dark: CGFloat) = (0.10, 0.14)
    /// What dims the window under a panel, and under a peek, which is a
    /// page over the page and wants the one behind further back.
    static let scrim = Color.black.opacity(0.10)
    static let scrimDeep = Color.black.opacity(0.22)
    /// What sets the page back under the raised address field in a light
    /// window. The cover there is the ground let through (Omnibox), which
    /// in a light window is white over what is most often a white page:
    /// nothing said the field was a layer over it. A panel's scrim over
    /// the cover makes the page a step darker than the card. In a dark
    /// window the cover is darker than the card already, and this is
    /// nothing.
    static let fieldDim = Color(nsColor: NS.fieldDim)
    /// A hint over a page in full screen, most often over a video: black
    /// let through and white on it, whatever the window's appearance.
    static let overPage = Color.black.opacity(0.72)
    static let overPageEdge = Color.white.opacity(0.6)
    /// A count that wants looking at: the unread badge on a pin.
    static let badge = Color(red: 0.93, green: 0.24, blue: 0.21)
    /// Something is recording: the Mac's own red, as its menu bar's dot.
    static let recording = Color(nsColor: .systemRed)
    /// A page using the camera, or the microphone: the Mac's own green and
    /// orange, as its menu bar's dots (CaptureSign).
    static let camera = Color(nsColor: .systemGreen)
    static let microphone = Color(nsColor: .systemOrange)

    // MARK: a private window (#352)

    /// What a private window's chrome is washed with where a space's colour
    /// would be — the column or the strip, the bookmarks bar, the ground
    /// round the page's card — so it can't be taken for a window that keeps
    /// things: indigo into violet, a gradient no space starts with, drawn
    /// as a space's is (SpaceGradient), held to the wash's band.
    static let privateWash = SpaceGradient(colours: [OKLab(lightness: 0.70, chroma: 0.14, hue: 275).hex,
                                                     OKLab(lightness: 0.70, chroma: 0.14, hue: 305).hex],
                                           angle: 160)
    /// At the strongest a space can have, so it reads at a glance.
    static let privateStrength = SpaceStrength.vivid

    // MARK: lunbrowser.com's

    /// The small word over a heading, as the site's eyebrow (--eyebrow in
    /// its css/tokens.css): the warm of its paper, deepened in a light
    /// window and lifted in a dark one, so a word of the site's
    /// ("Coming to iPhone") reads in its voice.
    static let eyebrow = Color(nsColor: NS.eyebrow)

    /// The same colours for the AppKit corners of the app — a text field's
    /// ink, a window's background — which want an NSColor and keep it.
    ///
    /// `more` is what a colour is with the Mac's Increase Contrast on
    /// (Contrast). The grounds and the ink stay: what moves is what is
    /// drawn between them. Quiet words are 7:1 on every ground of the plain
    /// look, a line or the edge of a control 3:1, and a grey something lies
    /// on a clear step further from its ground; still greys, so a window is
    /// Lun's and not drawn in black boxes (IncreaseContrastTests).
    enum NS {
        static let ground = pair(1.0, 0.11)
        static let deep = pair(1.0, 0.047)
        static let ink = pair(0.09, 0.93)
        static let muted = pair(0.353, 0.64, more: (0.22, 0.88))
        static let faint = pair(0.83, 0.32, more: (0.42, 0.60))
        static let hairline = pair(0.91, 0.20, more: (0.44, 0.56))
        static let wash = pair(0.937, 0.175, more: (0.87, 0.215))
        static let hover = pair(0.965, 0.15, more: (0.92, 0.18))
        static let frame = pair(0.955, 0.075)
        static let raised = pair(1.0, 0.13)
        static let fill = shade(0.07, 0.08, more: (0.12, 0.115))
        static let fillHover = shade(0.11, 0.13, more: (0.19, 0.17))
        static let rule = shade(0.10, 0.10, more: (0.50, 0.45))
        static let chip = shade(0.035, 0.04, more: (0.07, 0.08))
        static let soft = shade(0.75, 0.75, more: (0.95, 0.96))
        static let ring = shade(0.35, 0.35, more: (0.65, 0.65))
        static let drop = shade(0.16, 0.16, more: (0.55, 0.55))
        static let track = NSColor.asking(NSColor(white: 0.353, alpha: 0.55), NSColor(white: 0.64, alpha: 0.55),
                                          more: (NSColor(white: 0.30, alpha: 1), NSColor(white: 0.72, alpha: 1)))
        static let touched = shade(0.07, 0.07, more: (0.16, 0.14))
        static let picked = shade(0.10, 0.10, more: (0.18, 0.15))
        static let waiting = shade(0.4, 0.4, more: (0.85, 0.85))
        static let bracket = shade(0.18, 0.18, more: (0.55, 0.50))
        static let done = shade(0.6, 0.6, more: (0.95, 0.95))
        static let undone = pair(0.91, 0.20, more: (0.46, 0.47))
        static let number = shade(0.65, 0.65, more: (0.90, 0.92))
        static let placeFill = shade(0.06, 0.06, more: (0.12, 0.12))
        static let place = shade(0.3, 0.3, more: (0.80, 0.80))
        static let placeRest = shade(0.12, 0.12, more: (0.50, 0.50))
        static let placeName = shade(0.78, 0.78, more: (1, 1))
        static let placeNameRest = shade(0.48, 0.48, more: (0.88, 0.92))
        /// What is selected in a field: about a tenth of the ink, where the
        /// Mac's own is a block of its accent colour. A tab's own field, on
        /// the grey of its row, a hundredth less.
        static let selection = shade(0.12, 0.12, more: (0.26, 0.22))
        static let selectionInTab = shade(0.11, 0.11, more: (0.25, 0.21))
        static let edgeLift = NSColor.veil(0.05, 0.08, more: (0.50, 0.50))
        static let edgeFloat = NSColor.veil(0.08, 0.10, more: (0.50, 0.50))
        static let edgeMore = NSColor.veil(0, 0, more: (0.50, 0.50))
        /// 8% of the Mac's label colour, which is itself 216 in 255 of
        /// black, or of white in a dark window.
        static let cardEdge = NSColor.veil(0.08 * 216 / 255, 0.08 * 216 / 255, more: (0.50, 0.50))
        /// The same round each page of a split, whose stage is AppKit's and
        /// always took the 8% whole.
        static let paneEdge = NSColor.veil(0.08, 0.08, more: (0.50, 0.50))
        static let fieldDim = NSColor(name: nil) { appearance in
            appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? .clear : NSColor(white: 0, alpha: 0.10)
        }
        static let knob = NSColor.asking(.white, NSColor(white: 1, alpha: 0.16), more: (.white, NSColor(white: 1, alpha: 0.24)))

        /// The ink, let through.
        private static func shade(_ light: CGFloat, _ dark: CGFloat, more: (light: CGFloat, dark: CGFloat)) -> NSColor {
            .asking(NSColor(white: 0.09, alpha: light), NSColor(white: 0.93, alpha: dark),
                    more: (NSColor(white: 0.09, alpha: more.light), NSColor(white: 0.93, alpha: more.dark)))
        }
        /// The Agent Lab's stage, dark in either appearance so the page
        /// on it is what stands out; and the words on the stage.
        static let stage = NSColor(white: 0.08, alpha: 1)
        /// The dots on the stage, and the light in its middle.
        static let stageDot = NSColor(white: 1, alpha: 0.06)
        static let stageGlow = NSColor(white: 0.115, alpha: 1)
        static let stageInk = NSColor(white: 1, alpha: 0.62)
        /// The Lab's bar, steps and status line, a step off the stage;
        /// their words; the lines between them; and a field or chip on them.
        static let stageRaised = NSColor(white: 0.095, alpha: 1)
        static let stageText = NSColor(white: 0.93, alpha: 1)
        static let stageLine = NSColor(white: 1, alpha: 0.06)
        static let stageFill = NSColor(white: 1, alpha: 0.08)
        /// The page's frame on the stage, and the ring round it.
        static let stageShell = NSColor(white: 0, alpha: 1)
        static let stageRing = NSColor(white: 1, alpha: 0.14)
        /// The resting traffic lights, drawn by hand when the app is behind.
        static let resting = pair(0.80, 0.30)
        static let safe = tint(light: (0.08, 0.50, 0.24), dark: (0.29, 0.87, 0.50))
        static let unsafe = tint(light: (0.71, 0.33, 0.04), dark: (0.98, 0.75, 0.14))
        /// As far from the Mac's red as 4.5:1 asks for and no further, on the
        /// ground that asks most: under the pointer (`fillHover`), on a card
        /// of a page or in a new tab's field that wears a space's colour
        /// (ReadableGreysTests). At 80% the Mac's own was 2:1 there.
        static let danger = tint(light: (0.69, 0.02, 0.07), dark: (1.0, 0.605, 0.55))
        // #A8521B and #F0A46E, the site's.
        static let eyebrow = tint(light: (168.0 / 255, 82.0 / 255, 27.0 / 255), dark: (240.0 / 255, 164.0 / 255, 110.0 / 255))

        // A file of data's parts (DataPages.swift), each 4.5:1 or more on
        // `ground`: names and numbers, strings, words such as true and an
        // attribute's name, and comments.
        static let codeName = tint(light: (0.016, 0.318, 0.647), dark: (0.612, 0.863, 0.996))
        static let codeString = tint(light: (0.639, 0.082, 0.082), dark: (0.808, 0.569, 0.471))
        static let codeWord = tint(light: (0.478, 0.243, 0.616), dark: (0.773, 0.525, 0.753))
        static let codeComment = tint(light: (0.247, 0.478, 0.247), dark: (0.498, 0.690, 0.412))

        private static func tint(light: (CGFloat, CGFloat, CGFloat), dark: (CGFloat, CGFloat, CGFloat)) -> NSColor {
            func plain(_ c: (CGFloat, CGFloat, CGFloat)) -> NSColor { NSColor(srgbRed: c.0, green: c.1, blue: c.2, alpha: 1) }
            return .asking(plain(light), plain(dark), more: (stronger(light, dark: false), stronger(dark, dark: true)))
        }

        /// A colour that says something, with Increase Contrast on: as much
        /// black over it (white, in a dark window) as 7:1 asks for on a card
        /// of rows, `fill` over the ground a panel or what floats has. One
        /// that is there already is left as it is.
        private static func stronger(_ c: (CGFloat, CGFloat, CGFloat), dark: Bool) -> NSColor {
            let colour = PageColour(red: c.0, green: c.1, blue: c.2), grey = dark ? 0.234 : 0.891
            let card = PageColour(red: grey, green: grey, blue: grey)
            var alpha = 0.0
            while alpha < 1, colour.under(.init(black: !dark, alpha: alpha)).contrast(card) < 7 { alpha += 0.02 }
            let found = colour.under(.init(black: !dark, alpha: min(alpha, 1)))
            return NSColor(srgbRed: found.red, green: found.green, blue: found.blue, alpha: 1)
        }

        private static func pair(_ light: CGFloat, _ dark: CGFloat, more: (light: CGFloat, dark: CGFloat)? = nil) -> NSColor {
            .asking(NSColor(white: light, alpha: 1), NSColor(white: dark, alpha: 1),
                    more: more.map { (NSColor(white: $0.light, alpha: 1), NSColor(white: $0.dark, alpha: 1)) })
        }
    }
}

/// The Mac's Increase Contrast (System Settings › Accessibility › Display).
/// The palette's colours ask here as each is drawn, so nothing else in the
/// code need know, and there is no switch for it in Settings.
///
/// Turned on or off while Lun runs, AppKit gives every window its appearance
/// anew, one set by name (Look, SpaceAppearance) too: SwiftUI hears it as
/// `colorSchemeContrast` and works its colours out again, and a view of
/// AppKit's as viewDidChangeEffectiveAppearance or updateLayer, where every
/// layer here that keeps a colour is given it afresh.
enum Contrast {
    /// Asked of the workspace, not of the appearance's name: it is on for
    /// the whole Mac or not at all, it holds for an appearance however it
    /// was come by, and AppKit keeps the answer and lets go of it before it
    /// tells anyone of a change. A few nanoseconds of the microsecond a
    /// colour takes to resolve, on whatever thread that is.
    static var more: Bool {
        testMore ?? NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast
    }

    /// A test's stand-in for the setting, as Motion.testReduceMotion is for
    /// Reduce Motion: the colours alone, resolved after it is set. Nothing
    /// already drawn is drawn again for it (see `pretend`).
    nonisolated(unsafe) static var testMore: Bool?

    /// The setting itself turned for a test run, this process alone: on,
    /// off, or nil for the Mac's own. By the call AppKit's own tests make,
    /// and then the one its notification centre gets as the setting is
    /// turned in System Settings, so everything after it goes as it goes
    /// there. False where this macOS has neither.
    @MainActor static func pretend(_ on: Bool?) -> Bool {
        let set = NSSelectorFromString("_setSystemAppearanceTestingOverrides:")
        let changed = NSSelectorFromString("_accessibilityDisplaySettingsDidChange:")
        let centre = NSWorkspace.shared.notificationCenter
        guard Store.testing, let method = class_getClassMethod(NSAppearance.self, set), centre.responds(to: changed) else { return false }
        typealias Setter = @convention(c) (AnyObject, Selector, UInt) -> Void
        let wanted: UInt = on.map { $0 ? 0x200 : 0x100 } ?? 0
        unsafeBitCast(method_getImplementation(method), to: Setter.self)(NSAppearance.self, set, wanted)
        centre.perform(changed, with: nil)
        return on.map { $0 == NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast } ?? true
    }
}

private extension NSColor {
    /// One colour in a light window and one in a dark, and in either the
    /// stronger of its `more` with Increase Contrast on, where it has them.
    static func asking(_ light: NSColor, _ dark: NSColor, more: (light: NSColor, dark: NSColor)? = nil) -> NSColor {
        NSColor(name: nil) { appearance in
            let dim = appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
            if let more, Contrast.more { return dim ? more.dark : more.light }
            return dim ? dark : light
        }
    }

    /// Black in a light window, white in a dark one, let through.
    static func veil(_ light: CGFloat, _ dark: CGFloat, more: (light: CGFloat, dark: CGFloat)) -> NSColor {
        asking(NSColor(white: 0, alpha: light), NSColor(white: 1, alpha: dark),
               more: (NSColor(white: 0, alpha: more.light), NSColor(white: 1, alpha: more.dark)))
    }
}

/// The greys of the column's rows, pins and buttons, for the ground they lie
/// on: the white's (the strip, a panel, the column with the page edge to
/// edge) or the window's beside the page's card, set by the column for
/// what is in it (see SideBar.onFrame). Read through the environment, so a
/// row, a pin or a door is the same view on either ground.
struct Greys {
    let wash: Color
    let hover: Color
    let tile: Color
    /// The hover of something resting on `tile` (a pinned square), a step
    /// stronger than it. The plain `hover` is fainter than `tile`, so a pin
    /// under the pointer faded instead.
    let tileHover: Color
    let pinLive: Color
    /// The live and hovered greys for a row lying on a tile (a Split View
    /// tab's panes), so the two together land where the plain ones do.
    let washOnTile: Color
    let hoverOnTile: Color
    /// What the tab you're on lies on: beside the page's card a card of its
    /// own, lifted off the column (see Elevated); on the white, the wash, as
    /// white on white would be a shadow alone.
    let raised: Color
    let lifts: Bool
    /// The quiet ink of a tab's title that isn't live, the same way: on
    /// the plain ground Palette.muted exactly, on a space's Rich or Vivid
    /// colour as far from it as Palette.muted is from the plain ground,
    /// where the opaque grey lost a third of its contrast.
    let muted: Color
    /// The faintest ink, New tab's, the same way: on Vivid the opaque grey
    /// all but vanished into the colour.
    let faint: Color
    /// A split's outline and the lines between its pages, let through: on
    /// the plain ground Palette.hairline as it looks over a tile, where on
    /// glass the opaque one was a solid near-white line (#1539). Beside the
    /// page's card in a light window it is a touch lighter than the tile,
    /// so there it is white.
    let hairlineOnTile: Color
    /// The same over the split you're on (`raised`).
    let hairlineOnRaised: Color
    /// Full ink and its half step back, a warning's colour and a mark's in
    /// the space's: Palette's own, but for a row on a page's colour, which
    /// may be neither light nor dark (on(_:)). There all are its ink, as a
    /// colour of its own could be lost on the page's.
    var ink = Palette.ink
    var soft = Palette.soft
    var warning = Palette.unsafe
    var onPage = false
    func accent(_ space: Color?) -> Color { onPage ? ink : Palette.accent(space) }
    /// For what has Palette's opaque greys anywhere else (the bookmarks bar).
    var quiet: Color { onPage ? muted : Palette.muted }
    var over: Color { onPage ? hover : Palette.hover }

    // Black in a light window, white in a dark one, at the strength that
    // lands on the same grey as Palette's over the ground they lie on (the
    // white, or the frame beside the card). On that ground nothing changes;
    // on a space's colour or gradient they take its tint, where an opaque
    // grey sat on it as a grey patch (Drice, 18 Nov 2026).
    //
    // Second in each, its strength with Increase Contrast on (Contrast).
    // White over a dark column takes more from the words on it than black
    // does over a light one, so there the grounds take a smaller step.
    static let white = Greys(wash: shade(0.07, 0.08, more: (0.14, 0.11)), hover: shade(0.04, 0.05, more: (0.09, 0.075)),
                             tile: shade(0.055, 0.06, more: (0.11, 0.09)), tileHover: shade(0.085, 0.095, more: (0.16, 0.13)),
                             pinLive: shade(0.11, 0.14, more: (0.20, 0.18)),
                             washOnTile: shade(0.0294, 0.0342, more: (0.06, 0.055)), hoverOnTile: shade(0.02, 0.025, more: (0.045, 0.04)),
                             raised: shade(0.07, 0.08, more: (0.14, 0.11)), lifts: false,
                             muted: shade(0.647, 0.5955, more: (0.80, 0.88)), faint: shade(0.17, 0.236, more: (0.60, 0.55)),
                             hairlineOnTile: shade(0.037, 0.044, more: (0.50, 0.50)),
                             hairlineOnRaised: shade(0.0215, 0.023, more: (0.50, 0.50)))
    static let frame = Greys(wash: shade(0.07, 0.08, more: (0.14, 0.11)), hover: shade(0.04, 0.05, more: (0.09, 0.075)),
                             tile: shade(0.065, 0.08, more: (0.12, 0.11)), tileHover: shade(0.095, 0.115, more: (0.17, 0.15)),
                             pinLive: shade(0.11, 0.14, more: (0.20, 0.18)),
                             washOnTile: shade(0.0324, 0.0452, more: (0.06, 0.065)), hoverOnTile: shade(0.02, 0.025, more: (0.045, 0.04)),
                             raised: paper, lifts: true,
                             muted: shade(0.631, 0.611, more: (0.80, 0.88)), faint: shade(0.1309, 0.2649, more: (0.60, 0.55)),
                             hairlineOnTile: pair(NSColor(white: 1, alpha: 0.16), NSColor(white: 1, alpha: 0.06),
                                                  more: (NSColor(white: 0, alpha: 0.50), NSColor(white: 1, alpha: 0.50))),
                             hairlineOnRaised: pair(NSColor(white: 0, alpha: 0.09), NSColor(white: 0, alpha: 0.022),
                                                    more: (NSColor(white: 0, alpha: 0.50), NSColor(white: 1, alpha: 0.50))))

    /// For the row above the page in the page's own colour (PageColour).
    /// Worked out here and not as it is drawn, so whoever asks says whether
    /// Increase Contrast is on, from colorSchemeContrast, and is drawn again
    /// when that changes.
    static func on(_ page: PageColour, more: Bool = false) -> Greys {
        let row = RowInk(on: page, more: more)
        let ink = row.ink.color, hover = row.hover.color, wash = row.wash.color
        return Greys(wash: wash, hover: hover, tile: hover, tileHover: wash, pinLive: wash,
                     washOnTile: hover, hoverOnTile: hover, raised: wash, lifts: false,
                     muted: row.muted.color, faint: row.muted.color, hairlineOnTile: hover, hairlineOnRaised: hover,
                     ink: ink, soft: ink, warning: ink, onPage: true)
    }

    /// White in a light window, in a dark one what 14% of white does to the
    /// column under it.
    private static let paper = pair(.white, NSColor(white: 1, alpha: 0.14), more: (.white, NSColor(white: 1, alpha: 0.18)))

    private static func shade(_ light: CGFloat, _ dark: CGFloat, more: (light: CGFloat, dark: CGFloat)) -> Color {
        Color(nsColor: .veil(light, dark, more: more))
    }

    private static func pair(_ light: NSColor, _ dark: NSColor, more: (light: NSColor, dark: NSColor)) -> Color {
        Color(nsColor: .asking(light, dark, more: more))
    }
}

private struct GreysKey: EnvironmentKey {
    static let defaultValue = Greys.white
}

extension EnvironmentValues {
    var greys: Greys {
        get { self[GreysKey.self] }
        set { self[GreysKey.self] = newValue }
    }

    /// The colour of the space on screen, nil for none: what Palette.accent
    /// is drawn from, for a view with no browser of its own to ask.
    @Entry var spaceTint: Color? = nil
}

/// Light, dark, or the Mac's own — the one choice that colours everything.
enum Look: String, CaseIterable, Identifiable {
    case light, dark, system

    var id: String { rawValue }

    var title: String {
        switch self {
        case .light: return "Light"
        case .dark: return "Dark"
        case .system: return "System"
        }
    }

    /// Light from dark and dark from light; following the Mac, the other of
    /// what it shows now.
    func opposite(darkNow: Bool) -> Look {
        switch self {
        case .light: return .dark
        case .dark: return .light
        case .system: return darkNow ? .light : .dark
        }
    }

    /// What the app is told to be. Nothing, for "system": the app then
    /// follows the Mac, and changes with it.
    var appearance: NSAppearance? {
        switch self {
        case .light: return NSAppearance(named: .aqua)
        case .dark: return NSAppearance(named: .darkAqua)
        case .system: return nil
        }
    }

    /// Set on the app rather than on the window, so every panel, alert and
    /// sheet — and every page, which follows the window it is in — agrees.
    ///
    /// Never from inside whatever is happening when it is asked for: the
    /// switch in Settings changes it from within an animation, over a panel
    /// in transition, and re-skinning every window in the middle of that is
    /// how a window ends up with a layer that takes clicks and shows
    /// nothing. The next turn of the run loop is soon enough.
    func apply() {
        let wanted = appearance
        DispatchQueue.main.async {
            guard NSApp.appearance !== wanted, NSApp.appearance?.name != wanted?.name else { return }
            NSApp.appearance = wanted
        }
    }
}

enum Metrics {
    /// The tab strip. The window's title bar is grown to match it so the
    /// traffic lights come down with the tabs — otherwise giving the row room
    /// to breathe just leaves it sitting below three buttons it used to line
    /// up with. Shorter tab bar, with the tabs across the top, takes it down
    /// to a few points above and below the 28-point tabs: a strip, not a
    /// toolbar. The column keeps the full band, as its first row shares it.
    /// Each window's own, as its tabs are laid out (TabLayout.strip).
    static func strip(sidebar: Bool, compact: Bool) -> CGFloat {
        sidebar ? 48 : compact ? 36 : 44
    }
    /// The row under the tabs across the top, with back, forward, reload and
    /// the page's address in it (AddressRow).
    @MainActor static var addressRow: CGFloat { Shared.prefs.compactStrip ? 36 : 44 }
    /// A tab across the top as it stands on the page's card: down to the
    /// strip's foot, and this tall.
    @MainActor static var standingTab: CGFloat { Shared.prefs.compactStrip ? 30 : 36 }
    /// With the tabs down the side the page is a card: this far from the
    /// window's edges (and from the column, folded away).
    static let cardGap: CGFloat = 8
    /// The window's radius less the gap, so the card's corners nest in the
    /// window's (16 − 8 on macOS 26); 10 on a macOS that won't say (#1272).
    @MainActor static let cardRadius: CGFloat = {
        let window = CGFloat(windowRadius)
        return window > 0 ? max(0, window - cardGap) : 10
    }()
    /// The radius macOS gives a browser window, read from one made like
    /// it (Windows.swift) and never shown; 0 on a macOS without the call.
    @MainActor static let windowRadius: Double = {
        let getter = NSSelectorFromString("_cornerRadius")
        let probe = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 400, height: 300),
                             styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
                             backing: .buffered, defer: true)
        probe.isReleasedWhenClosed = false
        guard probe.responds(to: getter) else { return 0 }
        typealias Get = @convention(c) (AnyObject, Selector) -> Double
        return unsafeBitCast(probe.method(for: getter), to: Get.self)(probe, getter)
    }()
    /// The page's outline on its card: round at all four corners, or at the
    /// bottom two only when the top of the card is square (CardClip.squareTop),
    /// the page's top a straight line under the row above it.
    static func cardOutline(_ corner: CGFloat, squareTop: Bool = false) -> UnevenRoundedRectangle {
        let top = squareTop ? 0 : corner
        return UnevenRoundedRectangle(topLeadingRadius: top, bottomLeadingRadius: corner,
                                      bottomTrailingRadius: corner, topTrailingRadius: top, style: .continuous)
    }
    /// A line of a list on one of Lun's own pages (History's visits): as
    /// tall as a tab standing in the column, and drawn as one is.
    static let pageRow: CGFloat = 36
    /// One with a second line under its name (a download's site and size).
    static let pageRowTall: CGFloat = 48
    /// The line along the page's top while it loads (LoadingLine): a
    /// hairline would be lost against a page's own top edge.
    static let loadingLine: CGFloat = 2
    /// The glow at the foot of a page with nothing to show yet (Hearth), as
    /// shares of the page's card: an ellipse a fifth wider than the card, so
    /// its ends are never seen, and lying on the card's foot, so only its
    /// upper half is.
    static let hearth: (across: CGFloat, high: CGFloat) = (1.2, 0.64)
    /// Where the first tab starts. The traffic lights run from 19 to 79 —
    /// measured, not guessed — so this leaves them the same air on their right
    /// that the window gives them on their left.
    static let lights: CGFloat = 100
    /// Back, forward and reload, at the far end of the row beside the
    /// bookmarks: three doors and the air before the next one.
    static let helm: CGFloat = 3 * 26 + 2 * 2 + 8
    /// The same three doors again, in the sidebar, where they sit right of
    /// the lights instead. The column already has 10 of horizontal padding
    /// of its own before this even starts. 72 put the back door's box 3
    /// points from the zoom button and its chevron 12, "a little tight"
    /// (feedback, 22 Oct 2026): at 80 the chevron is 20 points clear of the
    /// lights, about the 19 the window leaves on their left, as a toolbar's
    /// first item sits in Safari. A column too narrow for that gives back
    /// what it must (SideBar.lights), down to where it was.
    static let sideLights: CGFloat = 80
    /// The least of it the fold door may have: its box 3 points clear of
    /// the zoom button (SideBar.folds).
    static let sideLightsLeast: CGFloat = 72
    /// The three doors' own width, without the air after them.
    static let helmDoors: CGFloat = 3 * 26 + 2 * 4
    /// The same two, for the doors Settings leaves shown (idea 815): all
    /// three unless some are hidden, nothing when none is, or when they are
    /// in the row above the page (Toolbar).
    @MainActor static func helm(_ layout: TabLayout) -> CGFloat {
        let n = CGFloat(layout.rowHelmDoors)
        return n == 0 ? 0 : n * 26 + (n - 1) * 2 + 8
    }
    @MainActor static func helmDoors(_ layout: TabLayout) -> CGFloat {
        let n = CGFloat(layout.rowHelmDoors)
        return n == 0 ? 0 : n * 26 + (n - 1) * 4
    }
    /// Tabs are a fixed width rather than the width of their titles, so the
    /// cross always lands in the same place and the row never rearranges
    /// itself while you read it. They give way when there are too many:
    /// narrower than tabTitled they show their site's mark alone, and they
    /// stop at tabMinWidth, the mark and its air. Past that the row scrolls,
    /// inside its own edges.
    static let tabWidth: CGFloat = 186
    /// A titled tab's own parts, end to end (TabPill.titled): its air at
    /// the left, the mark, a gap, the title, a gap, the spring at its
    /// least, a gap, the slot the cross and the ring take (kept while
    /// empty, so the title doesn't move under the pointer), its air at the
    /// right. Everything but the title.
    static let tabLead: CGFloat = 11
    static let tabTrail: CGFloat = 7
    static let tabMark: CGFloat = 15
    static let tabSpacing: CGFloat = 6
    static let tabSpring: CGFloat = 2
    static let tabCloseSlot: CGFloat = 15
    static let tabFixed: CGFloat = tabLead + tabMark + tabSpacing + tabSpacing + tabSpring + tabSpacing + tabCloseSlot + tabTrail
    /// The least a title is given: three letters and the "…", as most
    /// titles' letters run at 12.5 points ("Rec…" is 32, "Wea…" 35). Less
    /// than that and a tab showed its mark and a lone "…", or a letter or
    /// two, which says nothing a mark alone doesn't; it shows the mark
    /// alone instead.
    static let tabTitleRoom: CGFloat = 36
    /// A sign before the title (a blocked window, a translation), framed
    /// this wide; the bare ones (a script's flask, a private eye, the
    /// recording dot) are a symbol of 9 or 10 points, about tabGlyph.
    static let tabSign: CGFloat = 17
    static let tabGlyph: CGFloat = 12
    /// 104: narrower than this a tab is its mark alone.
    static let tabTitled: CGFloat = tabFixed + tabTitleRoom
    static let tabMinWidth: CGFloat = 36
    static let tabGap: CGFloat = 2
    /// A pinned tab is a square the height of the row, holding one letter.
    static let pinWidth: CGFloat = 36
    /// The square at the end of the row that opens a new page.
    static let plusWidth: CGFloat = 30
    /// What a full row of tabs still leaves past the plus to take the window
    /// by, as Chrome's does: the tabs give way before it. Without it they ran
    /// up to the buttons at the far end, and the corner the lights sit in was
    /// all of the row that moved the window.
    static let tabRowHold: CGFloat = 40
    /// The address field, in both the places it shows up.
    static let fieldWidth: CGFloat = 560
    /// The column of titles down the left, in the way that has one.
    /// 232 of it rows, and sideInset on either side of them.
    static let side: CGFloat = 248
    /// The air between the column's edges and its rows: the page's card
    /// stands as far from the column as from the window (cardGap).
    static let sideInset: CGFloat = 8
    /// The least the column with titles is pulled to, as Chrome's vertical
    /// tabs go: a site's mark and a few letters of its title. Narrower than
    /// the lights with back, forward and reload beside them, those three go
    /// down to a row of their own under the lights (SideBar.helmBelow).
    /// It was 176, and with Narrow to icons on 200: the column was either
    /// wide or the strip, with nothing between.
    static let sideMin: CGFloat = 120
    /// How far a line inside folders is set in, `depth` levels down: a
    /// whole step for each of the first few, as a group's tabs are under
    /// its name, then a small one, and no further past nestDeepest. Folders
    /// nest as deep as anyone likes (PinTree); set in a whole step each, a
    /// row eight down in the narrowest column had no room left for its
    /// title, so the levels past the first few read by their order and
    /// their fold marks more than by their distance from the edge.
    static let nestStep: CGFloat = 14
    static let nestStepDeep: CGFloat = 4
    static let nestWhole = 3
    static let nestDeepest = 6
    static func nestInset(_ depth: Int) -> CGFloat {
        let depth = max(0, min(depth, nestDeepest))
        return CGFloat(min(depth, nestWhole)) * nestStep + CGFloat(max(0, depth - nestWhole)) * nestStepDeep
    }
    /// How far past its edge the pointer may go and still be on a column
    /// out for a look (Fold.onColumn): a hand aiming at a row's close
    /// button, at the column's very edge, overshoots it by a few points.
    static let columnSlack: CGFloat = 24
    /// Pulled this far under sideMin, with Narrow to icons on, the column is
    /// the strip of icons (Preferences.narrowStrip). Between the two it stays
    /// at sideMin, so the least width with titles can be held and let go at
    /// without the strip coming at the slightest move.
    static let narrowLine: CGFloat = sideMin - 24
    static let sideMax: CGFloat = 440
    /// Favorites' tiles at the top of the column (Preferences.favorites):
    /// as tall as this where the column has the width, a tile never
    /// narrower than favoriteLeast, so a column of 176 takes three to a
    /// row, the narrowest two, and the usual width four, with a site's icon this big in
    /// each: Arc's, about half as tall again as a classic square.
    static let favoriteTile: CGFloat = 52
    static let favoriteLeast: CGFloat = 48
    static let favoriteIcon: CGFloat = 22
    /// A browser's app icon beside its name on Bring Things Over, about as
    /// tall as the name and the line under it.
    static let importIcon: CGFloat = 30
}

/// The house's corners, all continuous: a control inside a control (a
/// track's knob, a step, a chip), a row's wash or a door or a key, a card
/// of rows or a field, what floats over the page from a field (the
/// launcher, a list under it), and a panel or a question. A shape inside
/// another takes the outer's less the gap between them, so their curves run
/// alongside: a field's ring is 13 round a 10 field, 3 away.
enum Radius {
    static let control: CGFloat = 6
    static let row: CGFloat = 8
    static let card: CGFloat = 10
    static let float: CGFloat = 14
    static let panel: CGFloat = 16
    /// The address field alone in the middle of the window: rounder than a
    /// panel, as it is the one thing there.
    static let middle: CGFloat = 20
}

/// Three heights over the ground, one shadow each: a card lying on the column
/// (the tab you're on), one floating over the page (the address list, a
/// question), one over everything (the tab switcher). A hairline round each
/// keeps its edge where the shadow is too soft to; in the dark it is light.
enum Elevation {
    case lift, float, overlay
}

struct Elevated<S: InsettableShape>: ViewModifier {
    @Environment(\.colorScheme) private var scheme
    let height: Elevation
    let shape: S
    let fill: Color
    /// With the window on glass, the card is a pane of the same glass
    /// (PanelGlass) rather than `fill`, and casts its shadow only round
    /// itself: the shape it is cast from, under the pane, would show through.
    var glass: GlassStyle?
    /// How much of the shadow and the hairline there is, 0 to 1: a peek
    /// becoming the page it lay over comes down onto it (PeekPanel).
    var lift: Double = 1

    func body(content: Content) -> some View {
        let dark = scheme == .dark
        return content
            .background {
                if let glass {
                    ZStack {
                        lifted(shape.fill(.black))
                            .mask {
                                // Room for the deepest shadow round the card.
                                ZStack {
                                    Rectangle().padding(-120)
                                    shape.blendMode(.destinationOut)
                                }
                                .compositingGroup()
                            }
                        PanelGlass(style: glass, shape: shape, fill: fill)
                    }
                } else {
                    lifted(shape.fill(fill)).opacity(lift)
                }
            }
            .overlay {
                shape.strokeBorder(height == .lift ? Palette.edgeLift : Palette.edgeFloat, lineWidth: dark ? 1 : 0.5)
                    .opacity(lift)
                    .allowsHitTesting(false)
            }
    }

    @ViewBuilder private func lifted(_ card: some View) -> some View {
        let dark = scheme == .dark
        switch height {
        case .lift:
            card.shadow(color: .black.opacity(dark ? 0.3 : 0.07), radius: 1.5, y: 1)
        case .float:
            card
                .shadow(color: .black.opacity(dark ? 0.3 : 0.04), radius: 3, y: 2)
                .shadow(color: .black.opacity(dark ? 0.5 : 0.12), radius: 18, y: 12)
        case .overlay:
            card
                .shadow(color: .black.opacity(dark ? 0.3 : 0.06), radius: 6, y: 4)
                .shadow(color: .black.opacity(dark ? 0.6 : 0.18), radius: 40, y: 28)
        }
    }
}

extension View {
    /// On a card at `height` over what it lies on (see Elevated), of
    /// `glass` when it is given; with less than a whole `lift`, on its way down.
    func elevated<S: InsettableShape>(_ height: Elevation, in shape: S, fill: Color = Palette.raised, glass: GlassStyle? = nil,
                                      lift: Double = 1) -> some View {
        modifier(Elevated(height: height, shape: shape, fill: fill, glass: glass, lift: lift))
    }
}

extension View {
    /// The shadow under what the hand has lifted out of its row and is
    /// carrying: a tab across the top, a pin, a tab's picture between
    /// windows. One lift for the three, which each had their own; deeper
    /// in a dark window, as the elevations are. Nothing while not `held`.
    func carriedShadow(_ held: Bool = true) -> some View {
        modifier(CarriedShadow(held: held))
    }
}

private struct CarriedShadow: ViewModifier {
    @Environment(\.colorScheme) private var scheme
    let held: Bool

    func body(content: Content) -> some View {
        content.shadow(color: .black.opacity(held ? (scheme == .dark ? 0.4 : 0.16) : 0), radius: 12, y: 4)
    }
}

/// The ground of the tab you're on: a card lifted off the column, or on the
/// white the wash (Greys.raised).
struct LiveGround: View {
    @Environment(\.greys) private var greys
    var radius: CGFloat = 10
    /// A solid card in place of the raised grey: a pinned square in colour
    /// (PinColour), which the space's colour doesn't show through.
    var solid = false

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        let fill = solid ? Palette.raised : greys.raised
        if greys.lifts {
            Color.clear.elevated(.lift, in: shape, fill: fill)
        } else {
            // With Increase Contrast on every title is as dark as this
            // tab's, and the wash alone is 1.4:1: an edge says which it is.
            shape.fill(fill)
                .overlay { shape.strokeBorder(Palette.edgeMore, lineWidth: 1).allowsHitTesting(false) }
        }
    }
}

/// A title on one line that fades out at its end where it doesn't fit, rather
/// than being cut at three dots. One that fits is drawn as it is.
struct FadingLine: View {
    let text: String
    var fade: CGFloat = 16
    /// In a list whose rows are drawn often, measured once for a text at a
    /// width; the layout only decides which of the two to show.
    var body: some View {
        ViewThatFits(in: .horizontal) {
            Text(text).lineLimit(1).fixedSize()
            Text(text).lineLimit(1).fixedSize()
                .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
                .clipped()
                .mask {
                    HStack(spacing: 0) {
                        Rectangle()
                        LinearGradient(colors: [.black, .clear], startPoint: .leading, endPoint: .trailing)
                            .frame(width: fade)
                    }
                }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(text)
    }
}

/// A tab standing on the page's card: round at the top, and at the foot two
/// small curves out to either side, so the two are one piece.
struct StandingTab: Shape {
    var radius: CGFloat = 10
    /// The curves at the foot: the tab you're on; a tab under the pointer
    /// stops at its own edges.
    var flares = true

    func path(in rect: CGRect) -> Path {
        let r = min(radius, rect.height / 2, rect.width / 2)
        var path = Path()
        path.move(to: CGPoint(x: rect.minX - (flares ? r : 0), y: rect.maxY))
        if flares {
            path.addArc(center: CGPoint(x: rect.minX - r, y: rect.maxY - r), radius: r,
                        startAngle: .degrees(90), endAngle: .degrees(0), clockwise: true)
        }
        path.addLine(to: CGPoint(x: rect.minX, y: rect.minY + r))
        path.addArc(center: CGPoint(x: rect.minX + r, y: rect.minY + r), radius: r,
                    startAngle: .degrees(180), endAngle: .degrees(270), clockwise: false)
        path.addLine(to: CGPoint(x: rect.maxX - r, y: rect.minY))
        path.addArc(center: CGPoint(x: rect.maxX - r, y: rect.minY + r), radius: r,
                    startAngle: .degrees(270), endAngle: .degrees(0), clockwise: false)
        if flares {
            path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY - r))
            path.addArc(center: CGPoint(x: rect.maxX + r, y: rect.maxY - r), radius: r,
                        startAngle: .degrees(180), endAngle: .degrees(90), clockwise: true)
        } else {
            path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY))
        }
        path.closeSubpath()
        return path
    }
}

/// The handle on an edge that pulls: the column's, the side panel's and the
/// one between two pages in Split View. Not a line the edge's whole height —
/// a short pill in the middle of it, as macOS and iPadOS draw theirs, that
/// grows a little and darkens under the pointer and while it is held. What
/// takes the pointer is still the whole edge; only the drawing is small.
enum Grip {
    static let width: CGFloat = 4
    /// Its length at rest, and under the pointer or held.
    static let rest: CGFloat = 28
    static let lit: CGFloat = 40
}

/// The pill itself (see Grip). `resting`: drawn, faint, before the pointer
/// comes; otherwise it is only there once the pointer is on the edge.
struct EdgeGrip: View {
    let lit: Bool
    var resting = false

    var body: some View {
        Capsule(style: .continuous)
            .fill(lit ? Palette.muted : Palette.faint)
            .frame(width: Grip.width, height: lit ? Grip.lit : Grip.rest)
            .opacity(lit || resting ? 1 : 0)
            .animation(Motion.quick, value: lit)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}

// One spring for anything that moves between two places, one for anything that
// arrives or leaves. Using the same two everywhere is most of why a thing feels
// like a single piece of software rather than a pile of views.
// When macOS Reduce Motion is on in System Settings, transitions become
// immediate so the interface does not jump or slide.
enum Motion {
    /// Whether interface transitions should be immediate, following the
    /// Mac's own accessibility setting.
    static var reduced: Bool {
        testReduceMotion ?? NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
    }

    /// A test run's stand-in for the Mac's Reduce Motion, so both ways can
    /// be seen whatever the Mac running it has chosen.
    nonisolated(unsafe) static var testReduceMotion: Bool?

    /// A test run's own length for a reveal: long, a fade can be looked at
    /// halfway on a Mac that takes longer over one picture than the fade.
    nonisolated(unsafe) static var testReveal: TimeInterval?

    /// Whether the Mac is short of power: Low Power Mode is on, or it is hot
    /// enough that macOS is holding its processors back. Then the two springs
    /// below become a short ease-out. A spring keeps moving long after it
    /// looks done: glide takes about 0.5 s to settle, 30 frames that SwiftUI
    /// works out one by one on the main thread, which is the thread a busy or
    /// slowed Mac takes time from first, and every frame it misses shows as a
    /// stutter. 0.16 s is 10 frames, and is over before a missed one shows.
    /// Read at the moment something moves, so it follows the switch at once.
    /// Unless it is turned off in Settings › General (Preferences.lightMotion).
    static var light: Bool {
        guard lightOn else { return false }
        return lowPowerMode || ProcessInfo.processInfo.thermalState.rawValue >= ProcessInfo.ThermalState.serious.rawValue
    }

    /// The same switch, with Low Power Mode on and nothing else: idle tabs
    /// sleep sooner then (see Browser.sleepAfter). Heat alone doesn't count,
    /// since what a sleeping tab gives back is mostly memory, and a hot Mac
    /// has enough of that.
    static var savingPower: Bool {
        lightOn && lowPowerMode
    }

    /// The switch itself: on for everyone who never touched it (Drice, 25
    /// Nov 2026), as Preferences reads it.
    private static var lightOn: Bool {
        Store.settings.object(forKey: lightKey) as? Bool ?? true
    }

    nonisolated static let lightKey = "motion.light"

    /// Low Power Mode, from Battery in System Settings, or a test run's stand-in
    /// for it: only an admin can turn the real one on.
    nonisolated(unsafe) static var testLowPower: Bool?

    private static var lowPowerMode: Bool {
        testLowPower ?? ProcessInfo.processInfo.isLowPowerModeEnabled
    }

    static var glide: Animation? {
        reduced ? nil : light ? .easeOut(duration: 0.16) : .spring(response: gliding.response, dampingFraction: gliding.damping)
    }

    static var settle: Animation? {
        reduced ? nil : light ? .easeOut(duration: 0.16) : .spring(response: settling.response, dampingFraction: settling.damping)
    }

    /// Their springs' numbers, for SwiftUI above and for Core Animation
    /// below (`animation`), so the two move alike.
    static let gliding: (response: Double, damping: Double) = (0.34, 0.82)
    static let settling: (response: Double, damping: Double) = (0.30, 0.86)

    static var quick: Animation? {
        reduced ? nil : .easeOut(duration: 0.14)
    }

    /// Lit under the pointer in the column (View.hoverGround): at once as
    /// it comes, over `quick` as it goes.
    static func hover(_ on: Bool) -> Animation? {
        on ? nil : quick
    }

    // MARK: the rest of the vocabulary
    //
    // quick, settle and glide move things. The rest are for what they
    // don't cover, so that no view has to write a curve of its own: an
    // Animation literal belongs in this enum and nowhere else, and a
    // transition is one of the named ones under it (AnyTransition.card and
    // the rest). Each is nil when nothing should move.

    /// One thing fading into another with nothing moving: a page's cover,
    /// the line a tab says at rest, a hint. A fade is what Reduce Motion
    /// asks for in place of movement, so the Mac's setting leaves it.
    static var dissolve: Animation? {
        .easeOut(duration: 0.2)
    }

    /// The same kind shorter, for what is to be read as it comes: there
    /// before what it rides on has come to rest (AnyTransition.peek), and a
    /// page, or what covered it, there sooner. A fade too, so the Mac's
    /// Reduce Motion leaves it.
    static var reveal: Animation? {
        .easeOut(duration: duration(.reveal))
    }

    /// Something meant to be watched arrive, not just to be there: the
    /// column's buttons changing ends.
    static var slow: Animation? {
        reduced ? nil : light ? .easeOut(duration: 0.16) : .easeInOut(duration: 0.45)
    }

    /// The wordmark being written, l then u then n (LogomarkWritten).
    static var drawn: Animation? {
        reduced ? nil : .easeInOut(duration: 0.9)
    }

    /// The welcome's words under that mark, coming while it is still being
    /// written: after it, there was nothing to choose for 1.3 s.
    static var words: Animation? {
        reduced ? nil : .easeOut(duration: light ? 0.16 : 0.3).delay(0.35)
    }

    /// The space's sign at the column's foot, turning over as a space comes.
    /// Not the rows: those go a frame at a time (SwipeGlide), since an
    /// animation took a page of the map from where it was parked (#340).
    static var carry: Animation? {
        reduced ? nil : .easeOut(duration: 0.22)
    }

    /// The column fading in place under Reduce Motion (fadesColumn).
    static var columnFade: Animation? {
        fadesColumn ? .easeInOut(duration: fade) : nil
    }

    /// A refusal: the field shivers and stops (Shake, whose travel this
    /// takes from 0 to 1).
    static var shake: Animation? {
        reduced ? nil : .easeOut(duration: 0.5)
    }

    /// Work going on for as long as it lasts: Translate's sign breathing and
    /// its line running along while a page is being translated. It repeats
    /// until the view sets it back, so it stays off where nothing should
    /// move or the Mac is saving power.
    static var working: Animation? {
        reduced || light ? nil : .easeInOut(duration: 0.9).repeatForever()
    }

    // The Liquid Glass under the tab you are on (LensArrival). The pane
    // fades in well before it has settled, so the tab picked is lit at once
    // and what is left to see is it coming to rest: damped all the way,
    // since one that bounced was the thing to watch rather than the tab.

    /// The pane settling into its place.
    static var lensSettle: Animation? {
        reduced ? nil : light ? .easeOut(duration: 0.16) : .spring(response: 0.30, dampingFraction: 1)
    }

    /// The pane fading in.
    static var lensFadeIn: Animation? {
        reduced ? nil : .easeOut(duration: 0.13)
    }

    /// The last tab's pane going.
    static var lensFadeOut: Animation? {
        reduced ? nil : .easeOut(duration: 0.17)
    }

    /// When that one is gone, and can be taken away.
    static let lensGone: TimeInterval = 0.2

    /// How far short of its place the pane starts and how large, and how far
    /// past its own the last one drifts and how small it gets.
    static let lensIn: (short: CGFloat, scale: CGFloat) = (11, 0.975)
    static let lensOut: (past: CGFloat, scale: CGFloat) = (5, 0.985)

    /// The kinds by name, for AppKit and Core Animation, which take a
    /// length and a curve rather than an Animation.
    enum Kind {
        case quick, settle, glide, dissolve, slow
        /// A page or what covered it fading: shorter than a dissolve, so
        /// the page is there sooner. Kept under Reduce Motion, as a fade is.
        case reveal
    }

    /// How long a kind takes, nought when nothing should move: for an
    /// NSAnimationContext, a CAAnimation, or whatever has to wait one out.
    static func duration(_ kind: Kind) -> TimeInterval {
        switch kind {
        case .quick: return reduced ? 0 : 0.14
        case .settle: return reduced ? 0 : light ? 0.16 : 0.30
        case .glide: return reduced ? 0 : light ? 0.16 : 0.34
        case .dissolve: return 0.2
        case .slow: return reduced ? 0 : light ? 0.16 : 0.45
        case .reveal: return testReveal ?? 0.12
        }
    }

    /// What is left of a move once the thing is already put where it goes:
    /// `left` laid on top of it, running down to nothing in a kind's own
    /// motion. Core Animation's, on a layer. Several can run on one layer at
    /// a time and add up, so a move begun in the middle of another goes on
    /// from where the thing is seen, at the speed it has. nil where it is
    /// simply there: nothing left, or nothing should move.
    static func leftover(_ left: CGFloat, of keyPath: String, _ kind: Kind) -> CABasicAnimation? {
        let length = duration(kind)
        guard left != 0, length > 0 else { return nil }
        let move: CABasicAnimation
        if kind == .settle, !light {
            let spring = CASpringAnimation(keyPath: keyPath)
            spring.mass = 1
            spring.stiffness = pow(2 * .pi / settling.response, 2)
            spring.damping = 4 * .pi * settling.damping / settling.response
            spring.duration = spring.settlingDuration
            move = spring
        } else {
            move = CABasicAnimation(keyPath: keyPath)
            move.duration = length
            // Short of power, settle and glide are an ease-out (`light`).
            move.timingFunction = light ? timing(.quick) : timing(kind)
        }
        move.fromValue = left
        move.toValue = 0
        move.isAdditive = true
        return move
    }

    /// settle, worked out a frame at a time: for what fingers can take hold of
    /// in the middle of it, which SwiftUI's own animation doesn't let go of
    /// (PinchToTabs). What is left of `way` after `time`, set off at `speed`
    /// a second; nil once it is there, and never past it.
    static func left(of way: CGFloat, speed: CGFloat = 0, after time: TimeInterval) -> CGFloat? {
        let length = duration(.settle)
        guard way != 0, length > 0 else { return nil }
        if light {
            return time < length ? way * (1 - UnitCurve.easeOut.value(at: time / length)) : nil
        }
        let spring = Spring(response: settling.response, dampingRatio: settling.damping)
        // From `way` to nothing is `way` on top of the road from nothing to
        // its opposite.
        let left = way + spring.value(target: -way, initialVelocity: speed, time: time)
        return left * way > 0 && abs(left) > abs(way) * 0.001 ? left : nil
    }

    /// The curve AppKit runs a kind on. A spring has no bezier; the one the
    /// two springs get was fitted by eye to glide, and reads the same.
    static func timing(_ kind: Kind) -> CAMediaTimingFunction {
        switch kind {
        case .quick, .dissolve, .reveal: return CAMediaTimingFunction(name: .easeOut)
        case .settle, .glide: return CAMediaTimingFunction(controlPoints: 0.22, 1, 0.36, 1)
        case .slow: return CAMediaTimingFunction(name: .easeInEaseOut)
        }
    }

    /// AppKit's animator proxies moved in a kind's time, at once when
    /// nothing should move: `changes` sets `view.animator()` values.
    @MainActor static func run(_ kind: Kind, _ changes: () -> Void, then done: (@MainActor () -> Void)? = nil) {
        let length = duration(kind)
        guard length > 0 else {
            NSAnimationContext.runAnimationGroup { context in
                context.duration = 0
                changes()
            }
            done?()
            return
        }
        NSAnimationContext.runAnimationGroup({ context in
            context.duration = length
            context.timingFunction = timing(kind)
            context.allowsImplicitAnimation = true
            changes()
        }, completionHandler: done.map { done in { MainActor.assumeIsolated { done() } } })
    }

    /// A panel of AppKit's coming on, once it is placed and in order: faded
    /// in, as a card SwiftUI draws arrives, where it was simply there. A
    /// fade, so the Mac's Reduce Motion keeps it. Not on a test run, which
    /// reads what a window shows the moment it is up.
    @MainActor static func arrive(_ window: NSWindow) {
        guard !Store.testing else { return }
        window.alphaValue = 0
        run(.reveal) { window.animator().alphaValue = 1 }
    }

    /// The same panel going: faded out, then `gone` (which takes it out of
    /// order). At once on a test run, as above.
    @MainActor static func leave(_ window: NSWindow, then gone: @escaping @MainActor () -> Void) {
        guard !Store.testing, window.isVisible else { return gone() }
        run(.reveal, { window.animator().alphaValue = 0 }, then: gone)
    }

    /// How far a tab gives while it is pressed (see Give): enough to feel
    /// under the pointer, about 3 points on a pill and 7 on a column row.
    static let give: CGFloat = 0.97

    /// The folded column or strip coming out over the page, and going back.
    /// On glide it was slow both ways, next to Arc and Dia timed frame by
    /// frame on the same Mac: each slides its sidebar 90% of the way out in
    /// about 95ms and back in about 70ms, where glide took over 200ms. These
    /// match them. Going in is damped all the way, since nothing is arriving
    /// to settle. Fold.slide moves the window's buttons on the same numbers,
    /// in Core Animation's terms.
    static func fold(out: Bool) -> (response: Double, damping: Double) {
        out ? (0.14, 0.86) : (0.13, 1)
    }

    /// How long the folded column takes to slide back in, or fade, and
    /// is still over the page: the spring's response (Motion.fold) runs a
    /// little past it.
    static var columnAway: TimeInterval {
        if fadesColumn { return fade }
        return reduced ? 0 : 0.2
    }

    /// When ⌘S's slide looks done: once the spring (Motion.docking) has its
    /// last frames behind it. A page too slow to be laid out as it goes
    /// (PageRide) is laid out at its own size then. At the spring's response
    /// alone, laying it out took a frame or three from
    /// the slide's last points (35 to 42 ms once a press on heavy pages).
    static func foldRested(out: Bool) -> TimeInterval {
        dockResponse * 1.5
    }

    /// ⌘S putting the column away or back beside the page. Longer than its
    /// coming out over the page on `fold`'s numbers: here the page goes with
    /// it, laid out again as it does (PageRide), and at 90% in 95ms there
    /// were two or three sizes of it to see, which read as a jump. Damped
    /// all the way, so the page never turns back on itself. 90% in 160ms.
    /// Out for a look beside the page too, the same both ways.
    static let dockResponse: Double = 0.26

    static func docking(out: Bool) -> Animation? {
        reduced ? nil : .spring(response: dockResponse, dampingFraction: 1)
    }

    static func folding(out: Bool) -> Animation? {
        if reduced { return nil }
        let spring = fold(out: out)
        return .spring(response: spring.response, dampingFraction: spring.damping)
    }

    /// Where Settings' "Page makes room for the sidebar" is kept
    /// (Preferences.sideMakesRoom).
    nonisolated static let makesRoomKey = "sidebar.makesRoom"

    /// With the Mac's Reduce Motion on, the column fades in place where it
    /// would slide, as Apple's own sidebars do under Reduce Motion: gone in
    /// one frame while everything else faded, it was hard to see where it
    /// went.
    static var fadesColumn: Bool {
        reduced
    }

    /// That fade's length.
    static let fade: TimeInterval = 0.2

    /// Motion.folding in Core Animation's terms, for the window's buttons,
    /// which a layer carries along with the column (Fold.slide).
    static func folding(out: Bool, keyPath: String) -> CABasicAnimation {
        spring(fold(out: out), keyPath: keyPath)
    }

    /// A kind in Core Animation's terms, for a view of AppKit's whose layer
    /// is moved by itself (SlidingHost): SwiftUI's own spring for settle and
    /// glide rather than the bezier `timing` stands in with, and the short
    /// ease-out they become when the Mac is short of power. Nil when nothing
    /// should move; a fade's kind (reveal, dissolve) is there under the Mac's
    /// Reduce Motion, and whoever asks for it moves nothing else on it.
    static func animation(_ kind: Kind, keyPath: String) -> CABasicAnimation? {
        let length = duration(kind)
        guard length > 0 else { return nil }
        if !light {
            if kind == .settle { return spring(settling, keyPath: keyPath) }
            if kind == .glide { return spring(gliding, keyPath: keyPath) }
        }
        let eased = CABasicAnimation(keyPath: keyPath)
        eased.timingFunction = light ? CAMediaTimingFunction(name: .easeOut) : timing(kind)
        eased.duration = length
        return eased
    }

    /// ⌘S's spring (docking) the same way, for the Split View's pages making
    /// room for one more and taking it back (PaneStage.slide): one slide, at
    /// the column's own pace. The window server runs it, so it needs no
    /// shorter curve on a Mac short of power, as ⌘S has none.
    static func docking(keyPath: String) -> CASpringAnimation {
        spring((response: dockResponse, damping: 1), keyPath: keyPath)
    }

    /// SwiftUI's spring of these numbers as Core Animation takes one.
    private static func spring(_ numbers: (response: Double, damping: Double), keyPath: String) -> CASpringAnimation {
        let spring = CASpringAnimation(keyPath: keyPath)
        spring.mass = 1
        spring.stiffness = pow(2 * .pi / numbers.response, 2)
        spring.damping = 4 * .pi * numbers.damping / numbers.response
        spring.duration = spring.settlingDuration
        return spring
    }

    /// How far above its place the find bar starts as it comes in at the
    /// page's top, and how far up it gets as it goes: less, since it is on
    /// its way and faded by then.
    static let barIn: CGFloat = -12
    static let barOut: CGFloat = -8

    /// The same both ways for what hangs from a box in the page (the
    /// accounts, Apple Passwords' code card): out from under it, a little.
    static let hung: CGFloat = -4

    // MARK: lengths that are one surface's own
    //
    // Each was tuned where it is used and keeps its number. They are here
    // so that no file sets a length of its own, and so Reduce Motion
    // reaches them: nought where nothing should move.

    /// A hint over the page that is read and never pressed (the pointer's
    /// lock, "esc again" in full screen): there a little sooner than it
    /// is gone.
    static func hint(shown: Bool) -> TimeInterval {
        reduced ? 0 : shown ? 0.15 : 0.2
    }

    /// The line under the address while a page loads, running on to where
    /// the load has got to.
    static var lineRuns: TimeInterval {
        reduced ? 0 : 0.2
    }

    /// The same line between two steps, going slowly on (LoadingCourse).
    static var lineCreeps: TimeInterval {
        reduced ? 0 : 8
    }

    /// That line fading once the page is there to read. A fade, so the
    /// Mac's Reduce Motion keeps it.
    static let lineFades: TimeInterval = 0.3

    /// The page zoomed to the column two fingers were tapped twice on, and
    /// back out again (SmartZoom).
    static var smartZoom: TimeInterval {
        reduced ? 0 : light ? 0.16 : 0.24
    }

    /// That move of a layer, over what it is left at. It starts and ends at
    /// rest: a page already there is moved, nothing arrives.
    static func smartZoomed(_ keyPath: String, from: NSValue, to: NSValue) -> CABasicAnimation {
        let move = CABasicAnimation(keyPath: keyPath)
        move.fromValue = from
        move.toValue = to
        move.duration = smartZoom
        move.timingFunction = timing(.slow)
        return move
    }

    /// The loading line's move through several places, each in its own time
    /// on an ease-out: one Core Animation move, so no timer and no frame of
    /// the main thread's. Nil where none of it takes any time.
    static func through(_ keyPath: String, from start: Double, _ legs: [LoadingCourse.Leg]) -> CAKeyframeAnimation? {
        let legs = legs.filter { $0.takes > 0 }
        let whole = legs.reduce(0) { $0 + $1.takes }
        guard whole > 0 else { return nil }
        var at = 0.0
        let move = CAKeyframeAnimation(keyPath: keyPath)
        move.values = [start] + legs.map(\.to)
        move.keyTimes = [0] + legs.map { at += $0.takes; return NSNumber(value: at / whole) }
        move.timingFunctions = legs.map { _ in timing(.quick) }
        move.duration = whole
        // Between steps it goes a point or so a frame at 60: a 120 Hz screen
        // need not run at full pace for it.
        move.preferredFrameRateRange = CAFrameRateRange(minimum: 30, maximum: 60, preferred: 60)
        return move
    }

    /// How far along an ease-out is, `time` of the way through it: Core
    /// Animation's own curve, for what has to know where a move of it stands
    /// (LoadingCourse.place).
    static func eased(_ time: Double) -> Double {
        var low = 0.0, high = 1.0
        for _ in 0..<24 {
            let s = (low + high) / 2
            if s * s * (1.74 - 0.74 * s) < time { low = s } else { high = s }
        }
        return low * low * (3 - 2 * low)
    }

    /// One space's page fading into the next while the rows slide
    /// (PaneStage.show), on timing(.dissolve).
    static var spaceFade: TimeInterval {
        reduced ? 0 : 0.15
    }

    /// When the Split View's pages are as good as in their places on
    /// docking's spring, 95% of the way: a page that made room gives way to
    /// its new layout then, while it still moves, not once it has stopped.
    static var panes: TimeInterval {
        reduced ? 0 : 0.2
    }

    /// A window's frame following what it holds (the downloads card as its
    /// list grows): tuned for a frame, which AppKit moves, not SwiftUI.
    static var resize: TimeInterval {
        reduced ? 0 : light ? 0.16 : 0.22
    }

    /// The floating video tucked down to a corner, and back to its size.
    static var tuck: TimeInterval {
        reduced ? 0 : 0.18
    }

    // MARK: what waits for a move
    //
    // A spring is on its place to the eye before it is at rest, and says
    // neither. What has to follow one waits these out.

    /// A glide as good as there: the page takes the room the column left
    /// (ContentView).
    static let glideLanded: TimeInterval = 0.42

    /// A glide at rest, about half a second and a little over: what would
    /// have cost it frames is done now (Browser.columnTurning).
    static let glideRested: TimeInterval = 0.6

    /// How long the back and forward swipe's disc is seen going with its
    /// page before it leaves (PageView.go).
    static let swipeGone: TimeInterval = 0.32

    // MARK: what goes round, and what bumps once

    /// What repeats for as long as it is there. Core Animation's, since a
    /// SwiftUI animation that never ends lays the window out every frame.
    enum Loop {
        /// The ring in a tab while its page loads.
        case spin
        /// The glow under the address field, and an empty page's (Hearth).
        case breathe
    }

    /// `animation` made to go round as `loop` does (how long, at what pace,
    /// and for the breath its way back), or nil where it should hold still.
    /// The ring turns whatever is asked: it says a page is still coming,
    /// and a ring standing still says the page has stopped. The breath is
    /// only there to be looked at, and stops with the rest.
    static func loop<Turn: CAAnimation>(_ loop: Loop, _ animation: Turn) -> Turn? {
        switch loop {
        case .spin:
            animation.duration = 0.85
        case .breathe:
            guard !reduced else { return nil }
            animation.duration = 2.6
            animation.autoreverses = true
            animation.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            // A breath this slow looks no different at 30 frames a second.
            // Asked for no more, a 120 Hz screen need not run at full pace
            // while it is the only thing moving.
            animation.preferredFrameRateRange = CAFrameRateRange(minimum: 15, maximum: 30, preferred: 30)
        }
        animation.repeatCount = .infinity
        return animation
    }

    /// How many breaths the glow under the field takes before it rests, at
    /// the top of the last (Breath), until the window is looked at again;
    /// an empty page's (Hearth) the same.
    /// Breathing for ever, it had the Mac's window server draw the window
    /// again 30 times a second for as long as an empty tab was in front,
    /// 40-50% of a core (#493). A test asks for fewer.
    nonisolated(unsafe) static var breaths = 3

    /// How long a page shows nothing before the glow at its foot comes
    /// (Hearth): most pages have drawn by then and never have one.
    static let hearthAfter: TimeInterval = 0.25

    /// "Something just arrived here": how far a sign swells and how long it
    /// takes each way (the downloads door as a download starts). Under
    /// Reduce Motion it goes nowhere, for the same length: a keyframe of no
    /// length comes out as not a number, and AppKit stops the whole app
    /// over a transform like that.
    static func pulse(reduced: Bool = Motion.reduced, light: Bool = Motion.light) -> (peak: CGFloat, up: Double, down: Double) {
        let seconds = light ? 0.16 : 0.3
        return (reduced ? 1 : 1.35, seconds * 0.4, seconds * 0.6)
    }

    /// "It went here": the row, heading or space button something landed in
    /// behind the page (Warmth), washed in the space's colour once — how
    /// strong, and how long up and away again. A fade with nothing moving,
    /// so Reduce Motion keeps it.
    static let warm: (peak: Double, up: Double, down: Double) = (0.16, 0.1, 0.7)
    /// All of it.
    static var warmth: TimeInterval { warm.up + warm.down }

    /// A new download's file gliding from the click into the downloads
    /// button, with Settings › Appearance › Motion › Animate downloads: how long,
    /// shorter in Low Power Mode as the pulse is. It is moved a frame at a
    /// time on its own curve (DownloadFlight.glide), not by an Animation,
    /// since the button it aims at may still be coming in. Never under
    /// Reduce Motion: nothing is thrown then. `short`, once it has been seen
    /// a few times (DownloadFlight.isShort).
    static func flight(short: Bool = false, light: Bool = Motion.light) -> TimeInterval {
        short ? (light ? 0.3 : 0.38) : (light ? 0.4 : 0.6)
    }

    /// The downloads tab at the window's edge, the column folded away (see
    /// DownloadFlight): in on an ease-out, as the file sets off, and back
    /// out the way it came on an ease-in once the file is in.
    static var edgeIn: Animation? {
        reduced ? nil : .easeOut(duration: 0.2)
    }

    static var edgeOut: Animation? {
        reduced ? nil : .timingCurve(0.4, 0, 1, 1, duration: 0.26)
    }

    /// The check a finished download shows in its button for a moment,
    /// fading back to the arrow. A fade, as a dissolve is, a little quicker.
    static var checkFade: Animation? {
        .easeOut(duration: 0.16)
    }

    // MARK: what follows the fingers
    //
    // Two things are moved a frame at a time off the display, not by an
    // Animation: each sets off at the fingers' own speed or is caught again
    // halfway, which an Animation can't be. The arithmetic stays with each;
    // how hard its spring pulls is here with the rest. Under Reduce Motion
    // each is simply in its place, asked where it would start.

    /// The rows carried into place when a swipe between spaces is let go
    /// (SwipeGlide): how quickly the spring pulls, a second, critically
    /// damped. Most of the way in a tenth of a second, within a point of
    /// its place in a fifth. At 20, a slide took 0.4 s, and at 26 a third
    /// of a second: it felt slow, and the next stroke often had to wait
    /// for it.
    static let spacePull: Double = 34

    /// The floating video flung to a corner: critically damped, away at the
    /// hand's speed and into the corner without going past it. It is over
    /// when it has settled (Float.Flight), `within` at the very most.
    static let fling: (pull: CGFloat, within: CGFloat) = (15, 1)

    /// The same let back out from a side: underdamped (`damping` is the
    /// ratio), a little past its place and back to it.
    static let flingBack: (pull: CGFloat, damping: CGFloat, within: CGFloat) = (16, 0.5, 0.9)

    /// How far the page leans when the fingers have gone `travel` points
    /// across it, a door on the latch: it gives at once, 8.5 points where
    /// the swipe is armed, less and less after that, never more than 18.
    /// Not under Reduce Motion, where the disc alone says it.
    static func lean(_ travel: CGFloat) -> CGFloat {
        reduced ? 0 : 18 * (1 - exp(-max(0, travel) / 110))
    }
}

/// What the hand is told while it has hold of something: three taps of the
/// trackpad, for the places it can't see coming. Said here and nowhere
/// else, as what moves is in Motion: with every view picking a tap of its
/// own, a split shown felt like a button passed, and a tab carried past
/// another said nothing. Only for what the hand has just done itself, at the
/// moment it does it: a key, a menu, an animation or a script moving the
/// same thing taps nobody.
@MainActor
enum Touch {
    /// A place passed: a tab past another, a space's button, a line of the
    /// history list, a divider at half, the column at its usual width or as
    /// far as it goes, a strength with a name.
    case notch
    /// Letting go now does something: a swipe or a pinch armed, a split
    /// shown, the column down to icons, the floating video off into the
    /// side. And the top of the strength's dial, its last stop.
    case latch
    /// The same, taken back: letting go does nothing any more.
    case unlatch

    static func tap(_ touch: Touch) {
        listener?(touch)
        guard let wait = pace.wait(for: touch, at: ProcessInfo.processInfo.systemUptime) else {
            if pace.waiting == nil { later?.cancel() }
            return
        }
        guard wait > 0 else { return give(touch) }
        let work = DispatchWorkItem {
            guard let touch = pace.due(at: ProcessInfo.processInfo.systemUptime) else { return }
            give(touch)
        }
        later = work
        DispatchQueue.main.asyncAfter(deadline: .now() + wait, execute: work)
    }

    /// Told of every tap asked for, given or not: how a test, which has no
    /// hand on a trackpad, counts them.
    static var listener: ((Touch) -> Void)?

    private static var pace = Pace()
    /// The one waiting out the pace, if one is.
    private static var later: DispatchWorkItem?

    private static func give(_ touch: Touch) {
        // A hidden test run carries its own tabs about: the hand on this
        // Mac's trackpad is somebody else's.
        guard !(Store.testing && NSApp?.isHidden == true) else { return }
        NSHapticFeedbackManager.defaultPerformer.perform(touch == .latch ? .levelChange : .alignment, performanceTime: .now)
    }

    /// At most one tap in `least`, by the clock handed in. Closer than that
    /// two run together into a buzz, and neither says anything.
    ///
    /// Of two that come too close, the latch matters: it is the one you act
    /// on. So a notch gives way, being a place already behind the hand, with
    /// the next one to say itself; and a latch waits out the rest of the
    /// time rather than being lost, or played over the notch. An unlatch
    /// waits the same, since a latch felt and not taken back would be wrong.
    /// If the one is taken back by the other while it waits, both are
    /// dropped: the hand was told nothing, and nothing has changed for it.
    struct Pace {
        static let least: TimeInterval = 0.04

        private var last = -TimeInterval.infinity
        private(set) var waiting: Touch?

        /// How long until `touch` is to be given: 0 for now, nil for never.
        mutating func wait(for touch: Touch, at now: TimeInterval) -> TimeInterval? {
            if let waiting {
                if touch != .notch, touch != waiting { self.waiting = nil }
                return nil
            }
            let left = last + Pace.least - now
            if left > 0 {
                guard touch != .notch else { return nil }
                waiting = touch
                return left
            }
            last = now
            return 0
        }

        /// The wait is over: the one that waited, unless it was taken back.
        mutating func due(at now: TimeInterval) -> Touch? {
            guard let touch = waiting else { return nil }
            waiting = nil
            last = now
            return touch
        }
    }
}

/// Lun's wordmark: three letters from one round-ended stroke, drawn for Lun
/// with no typeface inside it, so it is ours to use anywhere. The logo is
/// always "lun"; in sentences the name stays "Lun". Filled with the non-zero
/// rule: the u's and the n's bowls cross their stems, and even-odd would cut
/// holes where they do. The same stroke is in Icon/icon.swift.
struct Logomark: Shape {
    /// The ink's own size, nothing outside it.
    static let canvas = CGSize(width: 143, height: 77)
    static let pen: CGFloat = 13

    /// Where the pen goes, in the canvas's own points: l, u, n, in the
    /// order a hand writes them.
    static let line: Path = {
        let half = Logomark.pen / 2
        var line = Path()
        // l
        line.move(to: CGPoint(x: half, y: half))
        line.addLine(to: CGPoint(x: half, y: 64 + half))
        // u
        line.move(to: CGPoint(x: 26 + half, y: 24 + half))
        line.addLine(to: CGPoint(x: 26 + half, y: 44 + half))
        line.addArc(center: CGPoint(x: 46 + half, y: 44 + half), radius: 20,
                    startAngle: .degrees(180), endAngle: .degrees(0), clockwise: true)
        line.addLine(to: CGPoint(x: 66 + half, y: 24 + half))
        line.move(to: CGPoint(x: 66 + half, y: 24 + half))
        line.addLine(to: CGPoint(x: 66 + half, y: 64 + half))
        // n
        line.move(to: CGPoint(x: 90 + half, y: 24 + half))
        line.addLine(to: CGPoint(x: 90 + half, y: 64 + half))
        line.move(to: CGPoint(x: 90 + half, y: 44 + half))
        line.addArc(center: CGPoint(x: 110 + half, y: 44 + half), radius: 20,
                    startAngle: .degrees(180), endAngle: .degrees(0), clockwise: false)
        line.addLine(to: CGPoint(x: 130 + half, y: 64 + half))
        return line
    }()

    /// How much larger than its canvas it is drawn in `rect`.
    static func scale(in rect: CGRect) -> CGFloat {
        min(rect.width / Logomark.canvas.width, rect.height / Logomark.canvas.height)
    }

    /// Into whatever frame this is given, centred, at the larger scale that
    /// still keeps it inside: an SVG viewBox's "meet".
    static func fit(_ rect: CGRect) -> CGAffineTransform {
        let scale = scale(in: rect)
        let x = rect.midX - Logomark.canvas.width * scale / 2
        let y = rect.midY - Logomark.canvas.height * scale / 2
        return CGAffineTransform(translationX: x, y: y).scaledBy(x: scale, y: scale)
    }

    func path(in rect: CGRect) -> Path {
        Logomark.line
            .strokedPath(StrokeStyle(lineWidth: Logomark.pen, lineCap: .round, lineJoin: .round))
            .applying(Logomark.fit(rect))
    }
}

/// The wordmark as the pen writes it, from nothing (`drawn` 0) to all three
/// letters (1): the welcome's first page. Drawn whole, it is Logomark.
struct LogomarkWritten: View {
    var drawn: CGFloat

    var body: some View {
        GeometryReader { box in
            let rect = CGRect(origin: .zero, size: box.size)
            Logomark.line.applying(Logomark.fit(rect))
                .trim(from: 0, to: drawn)
                .stroke(Palette.ink, style: StrokeStyle(lineWidth: Logomark.pen * Logomark.scale(in: rect), lineCap: .round, lineJoin: .round))
        }
        .aspectRatio(Logomark.canvas.width / Logomark.canvas.height, contentMode: .fit)
    }
}

// MARK: - how things arrive and leave
//
// Every surface comes and goes one of these ways, so a card is a card
// wherever it is. The animation that carries one goes on the container
// outside the `if`, `.animation(Motion.settle, value:)`: on the thing
// inserted it never runs.

extension AnyTransition {
    /// A card, a sheet, a question, a panel, a list under a field: up from
    /// a little smaller, from `anchor`, and back.
    static func card(from anchor: UnitPoint = .center) -> AnyTransition {
        .scale(scale: 0.97, anchor: anchor).combined(with: .opacity)
    }

    /// The same from its middle.
    static var card: AnyTransition { card() }

    /// A peek at a link: out of the link, at `anchor`, and back into it.
    /// It is seen well before it is full size, so its page can be read while
    /// it settles, and has gone before it is far on its way back.
    static func peek(from anchor: UnitPoint) -> AnyTransition {
        .asymmetric(insertion: .scale(scale: 0.86, anchor: anchor)
                        .combined(with: .opacity.animation(Motion.reduced ? nil : Motion.reveal)),
                    removal: .scale(scale: 0.92, anchor: anchor).combined(with: .opacity))
    }

    /// What comes in along an edge and leaves by it: a toast at the foot,
    /// the find bar at the top.
    static func bar(_ edge: Edge) -> AnyTransition {
        .move(edge: edge).combined(with: .opacity)
    }

    /// The find bar over a peek, as far as the stage's own slides over a
    /// tab's page (SlidingHost).
    static var findBar: AnyTransition {
        .asymmetric(insertion: .offset(y: Motion.barIn).combined(with: .opacity),
                    removal: .offset(y: Motion.barOut).combined(with: .opacity))
    }

    /// One page of several replacing another: in from where it is going,
    /// out the other way.
    static func page(forward: Bool) -> AnyTransition {
        .asymmetric(insertion: .offset(x: forward ? 40 : -40).combined(with: .opacity),
                    removal: .offset(x: forward ? -40 : 40).combined(with: .opacity))
    }

    /// A row joining a list or leaving it, a sub-list opening under its
    /// heading.
    static func row(from anchor: UnitPoint = .top) -> AnyTransition {
        .scale(scale: 0.94, anchor: anchor).combined(with: .opacity)
    }

    /// A card's other face: the one a step in comes from the trailing side
    /// and goes back to it, the one it came from waits on the leading side.
    /// A short way, and faded: the card stays where it is.
    static func face(_ edge: HorizontalEdge) -> AnyTransition {
        .offset(x: edge == .leading ? -24 : 24).combined(with: .opacity)
    }

    /// The pages a long swipe back or forward offers, in the disc's place:
    /// grown from the edge the swipe came from, and less far going than
    /// coming, since the page is already on its way.
    static func swiped(from anchor: UnitPoint) -> AnyTransition {
        .asymmetric(insertion: .opacity.combined(with: .scale(scale: 0.92, anchor: anchor)),
                    removal: .opacity.combined(with: .scale(scale: 0.96, anchor: anchor)))
    }

    /// The ground of the tab in front (LiveTurn): there in the first frame
    /// under the tab picked, faded where it was.
    static var ground: AnyTransition { .asymmetric(insertion: .identity, removal: .opacity) }

    /// What a tab wears under it when it isn't in front, a tile's grey or
    /// the one under the pointer: gone as the tab's ground comes, and back
    /// as that fades. The greys let what is under them through, and two at
    /// once were darker than either.
    static var resting: AnyTransition { .asymmetric(insertion: .opacity, removal: .identity) }

    /// A small sign: a badge, a tick, a count.
    static var pop: AnyTransition { pop(from: .center) }

    /// The same sign standing at one edge of a frame far wider than
    /// itself, as the swipe's disc does: grown from that edge. From the
    /// frame's middle it came in well inside the frame and slid out to its
    /// edge.
    static func pop(from anchor: UnitPoint) -> AnyTransition {
        .scale(scale: 0.6, anchor: anchor).combined(with: .opacity)
    }

    /// A line in a folder as the folder opens or folds: grown down from no
    /// height under the line above it, faded, so the lines under it slide
    /// with it, as in Arc. Faded alone, it came in where it would stand
    /// while the lines under it slid down through it (#1324). Only coming
    /// in: a line taken out is laid out no more (PinFolderHeading.fold).
    /// `height`: the line's own.
    static func folded(_ height: CGFloat) -> AnyTransition {
        .modifier(active: Folded(shown: 0, height: height), identity: Folded(shown: 1, height: height))
    }
}

/// How much of a line its folder shows (AnyTransition.folded, and a
/// folder folding shut): that share of its `height`, from the top, the
/// rest cut off. Whole, it is laid out as it would be without: a container
/// around it would keep a carried row's own zIndex and transaction from
/// the rows around it (Carried).
struct Folded: ViewModifier, Animatable {
    var shown: CGFloat
    let height: CGFloat

    var animatableData: CGFloat {
        get { shown }
        set { shown = newValue }
    }

    func body(content: Content) -> some View {
        content
            .frame(height: shown < 1 ? height * max(0, shown) : nil, alignment: .top)
            .clipShape(Cut(whole: shown >= 1))
            .opacity(shown)
    }

    /// Cut off at its foot; whole, nothing is: a line's drop mark stands
    /// just past its edge (PinFolderMark).
    private struct Cut: Shape {
        let whole: Bool

        func path(in rect: CGRect) -> Path {
            let far: CGFloat = 10_000
            let bottom = whole ? rect.maxY + far : rect.maxY
            return Path(CGRect(x: rect.minX - far, y: rect.minY - far, width: rect.width + 2 * far, height: bottom - rect.minY + far))
        }
    }
}

// MARK: - how things answer

/// Gives a little under a press and comes back when it is let go, as a tab
/// does (Give): a press is answered before what it does is seen. Dimmed
/// when it can't be pressed.
struct Gives: ButtonStyle {
    /// How far it gives; a large thing less, or it looks to jump.
    var to: CGFloat = Motion.give
    /// Whether it dims itself where it can't be pressed; not for one that
    /// already says so its own way.
    var dims = true

    func makeBody(configuration: Configuration) -> some View {
        Pressed(configuration: configuration, to: to, dims: dims)
    }

    private struct Pressed: View {
        let configuration: Configuration
        let to: CGFloat
        let dims: Bool
        @Environment(\.isEnabled) private var enabled
        @Environment(\.carried) private var carried

        var body: some View {
            configuration.label
                .opacity(enabled || !dims ? 1 : 0.4)
                .modifier(Give(pressed: configuration.isPressed && !carried, to: to))
        }
    }
}

extension EnvironmentValues {
    /// Picked up and carried along by the hand (a space's button, an
    /// extension's): its press lets go as the drag starts, as a tab's does
    /// (Pressing), so what is in hand is its own size.
    @Entry var carried = false
}

extension View {
    /// Tracks the pointer over it into `hovering`, the change eased as
    /// every hover is.
    func hovers(_ hovering: Binding<Bool>) -> some View {
        onHover { hovering.wrappedValue = $0 }
            .animation(Motion.quick, value: hovering.wrappedValue)
    }

    /// The one rule for hover in the column: what stands among its tabs and
    /// at its foot (New Tab, the headings, the doors, the spaces) lights the
    /// moment the pointer is on it, as a tab does, and goes dark softly.
    /// Eased both ways, they lagged behind the tabs in one move down the
    /// column. The tabs' own rows go dark at once too (Search #803).
    func hoverGround(_ hovering: Bool) -> some View {
        animation(Motion.hover(hovering), value: hovering)
    }

    /// A symbol bumped once when `value` changes, "something just arrived
    /// here", as the downloads door pulses (Motion.pulse). The bounce is
    /// the system's; where nothing should move the value it watches never
    /// changes, and the symbol holds still.
    func bumps<Value: Equatable>(on value: Value) -> some View {
        symbolEffect(.bounce, value: Motion.reduced ? nil : value)
    }
}

extension View {
    /// A row pressed as a whole that can't be a Button, since it holds
    /// buttons of its own or lies under other clicks: it gives under the
    /// press as a button does (Gives, by a tab's means: Pressing and Give)
    /// and does `act` on the click. A tap on a stack did the thing with
    /// nothing to say it had been pressed. After the row's contentShape.
    func pressed(to: CGFloat = 0.98, _ act: @escaping () -> Void) -> some View {
        modifier(PressedRow(to: to, act: act))
    }
}

private struct PressedRow: ViewModifier {
    let to: CGFloat
    let act: () -> Void
    @State private var down = false

    func body(content: Content) -> some View {
        content
            .modifier(Give(pressed: down, to: to))
            .modifier(Pressing(down: $down))
            .onTapGesture(perform: act)
    }
}

/// Hands what it draws whether the pointer is over it, eased as every
/// hover is: for one of many built in a loop (a swatch, a tile, a cell of
/// a grid), which has nowhere of its own to keep that.
struct Hovered<Label: View>: View {
    @ViewBuilder let label: (Bool) -> Label
    @State private var hovering = false

    var body: some View {
        label(hovering).hovers($hovering)
    }
}

/// A change made at once, from inside a control that slides a knob of its
/// own (Segmented, Switch): the knob still moves, on its own animation, and
/// what it sets in the window doesn't ride along on it. For what was set by
/// one of the Mac's controls, which carried no animation with it.
func atOnce(_ change: () -> Void) {
    withTransaction(Transaction(animation: nil), change)
}

/// A step of a drag (a slider pulled, a point carried): at once, and no
/// view's own `.animation(_:value:)` takes it up either. Each step then
/// draws once; a crossfade started by every step kept the window drawing
/// every frame (SpaceWash's, Tests/look_pace.py).
func whileDragged(_ change: () -> Void) {
    var transaction = Transaction(animation: nil)
    transaction.disablesAnimations = true
    withTransaction(transaction, change)
}

/// Wrong address, said without a dialog: the field shivers and stops.
struct Shake: GeometryEffect {
    var travel: CGFloat

    var animatableData: CGFloat {
        get { travel }
        set { travel = newValue }
    }

    func effectValue(size: CGSize) -> ProjectionTransform {
        guard !Motion.reduced else { return ProjectionTransform(.identity) }
        // Three there-and-backs, tapering to nothing, so it settles rather than
        // stopping mid-swing.
        let decay = 1 - travel
        return ProjectionTransform(
            CGAffineTransform(translationX: sin(travel * .pi * 6) * 7 * decay, y: 0)
        )
    }
}

extension View {
    /// What a popover holds, on the ground colour. From macOS 26 a popover
    /// clips what it holds to its own rounded glass, and the background
    /// fills its arrow too; before, an opaque background was drawn out to the
    /// content's square edges, past the popover's rounded corners (macOS 15,
    /// by email). There the popover is handed the colour and fills its own
    /// shape with it, arrow included. The bookmarks list and card were drawn
    /// as a rounded card of their own inside the popover, which left the
    /// arrow in the popover's lighter glass beside the darker card; they're
    /// on the ground as the rest are now.
    func popoverGround() -> some View {
        modifier(PopoverGround())
    }
}

private struct PopoverGround: ViewModifier {
    func body(content: Content) -> some View {
        if #available(macOS 26, *) {
            content.background(Palette.ground)
        } else {
            content.presentationBackground(Palette.ground)
        }
    }
}

/// The page as a card in the window, with the tabs down the side: round
/// corners, a hairline edge and a soft shadow under it. The shadow is drawn
/// by a shape behind the page, never by the page's own layers, which would
/// make WebKit's drawing go through it; the page's view is rounded by its own
/// layer as well (see StageView), since a web view is AppKit's and a clip of
/// SwiftUI's is not always carried down to it. Two pages side by side are a
/// card each, drawn by the stage that holds them (see PaneStage).
struct CardEdge: ViewModifier {
    let on: Bool
    /// Where the card lies in the view, for a card drawn over a page laid
    /// out larger than it (the window's page as ⌘S moves the column): the
    /// clip, ground and edge follow these, animated, and the page doesn't.
    var insets = EdgeInsets()
    var corner: CGFloat = Metrics.cardRadius
    /// The screen's scale, for the window's page: its edges on whole
    /// pixels, a hairline one pixel wide and no soft shadow around it, so
    /// the white of the page meets the window's grey on a sharp line. Zero
    /// keeps the soft card other cards are (the side panel, downloads).
    var scale: CGFloat = 0
    /// The window whose page this is, for the deep ground under the rows
    /// above a page that lies on it (DeepUnder). None for other cards.
    var page: Browser? = nil
    /// Whether the window's page leans, and how far down the view it starts
    /// (AbovePage). Never, for other cards.
    var leans: PageLeans = .never
    var pageTop: CGFloat = 0

    // One shape of view, on or off: a page whose view were rebuilt as the
    // card comes and goes (the tabs across the top, a video taking the
    // screen) would be handed to a new stage just as WebKit takes it to its
    // full screen window. Off, the clip reaches far past the page and cuts
    // nothing, and the edge and shadow are clear.
    func body(content: Content) -> some View {
        let shape = CardShape(on: on, insets: insets, corner: corner, scale: scale)
        let crisp = scale > 0
        content
            .clipShape(shape)
            .background {
                ZStack {
                    if crisp {
                        shape.fill(on ? Palette.ground : .clear)
                    } else {
                        shape
                            .fill(on ? Palette.ground : .clear)
                            .shadow(color: .black.opacity(on ? CardEdge.shadow : 0), radius: 6, y: 1)
                    }
                    if on, let page { DeepUnder(browser: page).clipShape(shape) }
                }
                .modifier(AbovePage(leans: leans, top: pageTop))
            }
            .overlay {
                shape
                    .strokeBorder(Palette.cardEdge.opacity(on && corner > 0 ? 1 : 0),
                                  lineWidth: crisp ? 1 / scale : 1)
                    .allowsHitTesting(false)
                    .modifier(AbovePage(leans: leans, top: pageTop))
            }
    }

    /// How dark the shadow is. The edge is Palette.cardEdge, and for the
    /// stage's own cards NS.paneEdge.
    static let shadow: Double = 0.07
}

/// Whether a page in the window leans under a swipe (StageView.lean): said
/// as it starts and once it is back, and watched only by what stands behind
/// it, so that nothing of SwiftUI's is run for a step in between.
final class PageLeans: ObservableObject {
    @Published var on = false
    static let never = PageLeans()
}

/// The ground and edge of a card with rows of the window's own above the
/// page in it, while that page leans: those of the rows alone. The page has
/// its own with it, and left whole, the card's would be a white strip behind
/// it with a hairline standing where the page was.
private struct AbovePage: ViewModifier {
    @ObservedObject var leans: PageLeans
    let top: CGFloat

    func body(content: Content) -> some View {
        content.clipShape(Rows(foot: leans.on ? top : nil))
    }

    /// Down to `foot`, and far past the card every other way.
    private struct Rows: Shape {
        let foot: CGFloat?

        func path(in rect: CGRect) -> Path {
            var all = rect.insetBy(dx: -10_000, dy: -10_000)
            if let foot { all.size.height = 10_000 + foot }
            return Path(all)
        }
    }
}

/// The card's outline: round at its corners, or, off, a rectangle reaching
/// far past the page on every side.
private struct CardShape: InsettableShape {
    let on: Bool
    var insets = EdgeInsets()
    var corner: CGFloat
    var scale: CGFloat = 0
    var inset: CGFloat = 0

    var animatableData: AnimatablePair<AnimatablePair<CGFloat, CGFloat>, AnimatablePair<AnimatablePair<CGFloat, CGFloat>, CGFloat>> {
        get { .init(.init(insets.top, insets.leading), .init(.init(insets.bottom, insets.trailing), corner)) }
        set {
            insets = EdgeInsets(top: newValue.first.first, leading: newValue.first.second,
                                bottom: newValue.second.first.first, trailing: newValue.second.first.second)
            corner = newValue.second.second
        }
    }

    func path(in rect: CGRect) -> Path {
        guard on else { return Path(rect.insetBy(dx: -10_000, dy: -10_000)) }
        func pixel(_ x: CGFloat) -> CGFloat { scale > 0 ? (x * scale).rounded() / scale : x }
        let card = CGRect(x: pixel(rect.minX + insets.leading), y: pixel(rect.minY + insets.top),
                          width: pixel(rect.width - insets.leading - insets.trailing),
                          height: pixel(rect.height - insets.top - insets.bottom))
        return RoundedRectangle(cornerRadius: max(0, corner), style: .continuous)
            .path(in: card.insetBy(dx: inset, dy: inset))
    }

    func inset(by amount: CGFloat) -> CardShape {
        var shape = self
        shape.inset += amount
        return shape
    }
}

/// An offset kept to the screen's pixels while it animates, so what it
/// moves is never drawn between two of them, resampled and soft.
struct PixelOffset: GeometryEffect {
    var offset: CGSize
    var scale: CGFloat

    var animatableData: CGSize.AnimatableData {
        get { offset.animatableData }
        set { offset.animatableData = newValue }
    }

    func effectValue(size: CGSize) -> ProjectionTransform {
        func pixel(_ x: CGFloat) -> CGFloat { scale > 0 ? (x * scale).rounded() / scale : x }
        return ProjectionTransform(CGAffineTransform(translationX: pixel(offset.width), y: pixel(offset.height)))
    }
}

/// The window's page cut to its card on every frame the card moves (see
/// StageView.clip): what the card is short of the page laid out under it,
/// across and down, and its corners, handed on as SwiftUI works each frame
/// out, so the page's edge and the card's are one.
struct CardClip: ViewModifier, Animatable {
    var card: EdgeInsets
    var corner: CGFloat
    let scale: CGFloat
    let on: Bool
    /// Round at the foot alone: the address row is the card's own top.
    var squareTop = false
    /// The card in the page's middle across (⌘S), or from its leading edge
    /// (the column's edge held): where the page is carried decides.
    var centred = true
    /// The page's top the bars cover, brought down over it in full screen:
    /// cut, card or not, so the page stays where it is (FullScreenReveal).
    var cut: CGFloat = 0
    /// Where the page is laid out in the window while ⌘S holds it
    /// (Browser.holdPage), not animated: the card is cut where it is, not
    /// in the page's middle or from its leading edge.
    var laid: EdgeInsets? = nil
    /// Where the card is going, not animated, while `laid` is set: what the
    /// pages are laid out for as they go along (PageRide).
    var goal = EdgeInsets()
    /// The pages laid out at `goal` at once (PageRide.whole).
    var whole = false

    var animatableData: AnimatablePair<AnimatablePair<CGFloat, CGFloat>,
                                       AnimatablePair<AnimatablePair<CGFloat, CGFloat>, AnimatablePair<CGFloat, CGFloat>>> {
        get { .init(.init(card.top, card.leading), .init(.init(card.bottom, card.trailing), .init(corner, cut))) }
        set {
            card = EdgeInsets(top: newValue.first.first, leading: newValue.first.second,
                              bottom: newValue.second.first.first, trailing: newValue.second.first.second)
            corner = newValue.second.second.first
            cut = newValue.second.second.second
        }
    }

    func body(content: Content) -> some View {
        func pixel(_ x: CGFloat) -> CGFloat { scale > 0 ? (x * scale).rounded() / scale : x }
        let across = CGSize(width: pixel(card.leading + card.trailing), height: pixel(card.top + card.bottom))
        let at = laid.map { CGPoint(x: pixel(card.leading - $0.leading), y: pixel(card.top - $0.top)) }
        func within(_ insets: EdgeInsets, _ laid: EdgeInsets) -> NSEdgeInsets {
            NSEdgeInsets(top: pixel(insets.top - laid.top), left: pixel(insets.leading - laid.leading),
                         bottom: pixel(insets.bottom - laid.bottom), right: pixel(insets.trailing - laid.trailing))
        }
        let ride = laid.map { PaneStage.Ride(now: within(card, $0), goal: within(goal, $0), whole: whole) }
        return content.background(Rider(across: on ? across : nil, corner: on ? max(0, corner) : 0, squareTop: squareTop,
                                        centred: centred, cut: pixel(max(0, cut)), at: on ? at : nil, ride: on ? ride : nil))
    }

    /// The card, measured in the window: the room it leaves across and
    /// down, inside this view's own size. Read as the stage lays itself
    /// out, so the two are always of the same moment: handed a size worked
    /// out before the stage had grown, the card was cut short for a frame.
    private struct Rider: NSViewRepresentable {
        let across: CGSize?
        let corner: CGFloat
        let squareTop: Bool
        let centred: Bool
        let cut: CGFloat
        let at: CGPoint?
        let ride: PaneStage.Ride?

        func makeNSView(context: Context) -> NSView { Unseen() }

        func updateNSView(_ view: NSView, context: Context) {
            guard let unseen = view as? Unseen, let window = view.window else { return }
            // The window's stage (PaneStage), or a page's own where that isn't up.
            if unseen.stage?.window !== window {
                unseen.stage = Self.find(in: window.contentView)
            }
            let card: (() -> CGSize)? = across.map { across in
                { [weak unseen] in
                    guard let unseen else { return .zero }
                    return CGSize(width: unseen.bounds.width - across.width, height: unseen.bounds.height - across.height)
                }
            }
            switch unseen.stage {
            case let panes as PaneStage: panes.clip(card: card, corner: corner, squareTop: squareTop, centred: centred, cut: cut, at: at, ride: ride)
            case let one as StageView: one.clip(card: card, corner: corner, squareTop: squareTop, centred: centred, cut: cut, at: at)
            default: break
            }
        }

        private static func find(in view: NSView?) -> NSView? {
            guard let view else { return nil }
            if view is PaneStage || view is StageView { return view }
            for sub in view.subviews { if let found = find(in: sub) { return found } }
            return nil
        }

        private final class Unseen: NSView {
            weak var stage: NSView?
            override func hitTest(_ point: NSPoint) -> NSView? { nil }
            override func viewDidMoveToWindow() {
                super.viewDidMoveToWindow()
                // The first frame's update may come before the window does.
                needsLayout = true
            }
        }
    }
}
