import SwiftUI
import AppKit

// The Colour… picker's field: one to three points of colour dragged about a
// pad, the space's look as they make it. One point is a colour of the
// space's own, two or three a gradient (Browser.setSpacePoints).
//
// Where a point lies is its colour: round the middle is the hue, as on a
// colour wheel, and out from the middle the chroma, from grey at the
// centre to the most the wash keeps at the rim. A wheel rather than hue
// across and lightness down, because the wash holds every colour's
// lightness to a narrow band anyway (OKLab.held): what is left to choose is
// which colour and how much of it, and a wheel lays exactly those two out,
// with no seam where red meets red again. The chroma at the rim is the
// most sRGB can show at that hue, so every step out is a step you see.
// A point keeps its lightness as it is dragged; the colour well beside the
// field sets that too, and any colour exactly.
//
// The pad's ground is the space's own wash, at its strength and grain, so
// the window's look is under the hand as it moves. Dots of the colours
// each place gives mark the wheel over it, faintly. With two points or
// more, a knob on the rim says which way the gradient runs; it turns by
// dragging anywhere along the rim.

/// The field as numbers: where a colour lies and what lies where. Places
/// are in a unit disc: x to the right, y down, the rim at one.
enum ColourField {
    /// The lightness a new point takes: the swatches'.
    static let lightness = 0.70

    /// The most chroma the wash keeps (OKLab.mostChroma) that sRGB can show
    /// at HUE and LIGHTNESS: the rim's.
    static func rim(lightness: Double, hue: Double) -> Double {
        var low = 0.0, high = OKLab.mostChroma
        if OKLab(lightness: lightness, chroma: high, hue: hue).inGamut { return high }
        for _ in 0..<18 {
            let mid = (low + high) / 2
            if OKLab(lightness: lightness, chroma: mid, hue: hue).inGamut { low = mid } else { high = mid }
        }
        return low
    }

    /// A place brought inside the disc.
    static func inside(_ place: CGPoint) -> CGPoint {
        let r = (place.x * place.x + place.y * place.y).squareRoot()
        guard r > 1 else { return place }
        return CGPoint(x: place.x / r, y: place.y / r)
    }

    /// The colour at PLACE, at LIGHTNESS: its hue the way round from the
    /// top, clockwise; its chroma how far out.
    static func colour(at place: CGPoint, lightness: Double) -> OKLab {
        let at = inside(place)
        let r = Double((at.x * at.x + at.y * at.y).squareRoot())
        let hue = degrees(at)
        let held = min(max(lightness, OKLab.lightnessBand.lowerBound), OKLab.lightnessBand.upperBound)
        return OKLab(lightness: held, chroma: r * rim(lightness: held, hue: hue), hue: hue)
    }

    /// Where COLOUR lies, as the wash holds it: the inverse of colour(at:).
    static func place(of colour: OKLab) -> CGPoint {
        let held = colour.held
        let hue = atan2(held.b, held.a) * 180 / .pi
        let most = rim(lightness: held.L, hue: hue)
        let r = most > 1e-9 ? min(1, held.chroma / most) : 0
        let radians = hue * .pi / 180
        return CGPoint(x: r * sin(radians), y: -r * cos(radians))
    }

    /// The way round from the top, clockwise, in degrees from 0 to 360.
    static func degrees(_ place: CGPoint) -> Double {
        let turned = atan2(Double(place.x), Double(-place.y)) * 180 / .pi
        return turned < 0 ? turned + 360 : turned
    }

    // MARK: points

    /// The colours with one more: the last one's turned a fifth of the way
    /// round, as far out and as light, so the gradient it makes is one you
    /// see at once. A first is the blue swatch. Never more than three.
    static func adding(to colours: [String]) -> [String] {
        guard colours.count < SpaceGradient.most else { return colours }
        guard let last = colours.last.flatMap(OKLab.init(hex:))?.held else {
            return colours + [SpaceGradient.swatches[7].hex]
        }
        let place = Self.place(of: last)
        let out = (place.x * place.x + place.y * place.y).squareRoot()
        let r = max(out, 0.7)
        let radians = (degrees(place) + 72) * .pi / 180
        let next = CGPoint(x: r * sin(radians), y: -r * cos(radians))
        return colours + [colour(at: next, lightness: last.L).hex]
    }

    /// The colours without the one AT: never fewer than one, as the field
    /// always keeps a colour (None, among the presets, takes it away).
    static func removing(_ at: Int, from colours: [String]) -> [String] {
        guard colours.count > 1, colours.indices.contains(at) else { return colours }
        var less = colours
        less.remove(at: at)
        return less
    }

    /// COLOUR with its hue turned by DEGREES, or its chroma moved by
    /// FURTHER of the way to the rim: VoiceOver's and the keys' steps.
    static func turned(_ colour: OKLab, by degrees: Double = 0, further: Double = 0) -> OKLab {
        let place = Self.place(of: colour)
        let out = Double((place.x * place.x + place.y * place.y).squareRoot())
        let r = min(1, max(0, out + further))
        let radians = (Self.degrees(place) + degrees) * .pi / 180
        return Self.colour(at: CGPoint(x: r * sin(radians), y: -r * cos(radians)), lightness: colour.held.L)
    }

    /// What a point's colour is called, for VoiceOver: the nearest of the
    /// swatches' hues, or grey, and how much of it there is.
    static func describe(_ colour: OKLab) -> String {
        let held = colour.held
        let place = Self.place(of: held)
        let out = Double((place.x * place.x + place.y * place.y).squareRoot())
        guard out > 0.12 else { return "Grey" }
        let hue = atan2(held.b, held.a) * 180 / .pi
        let named = SpaceGradient.swatches.prefix(12).min { a, b in
            distance(hue, OKLab(hex: a.hex)) < distance(hue, OKLab(hex: b.hex))
        }?.name ?? "Colour"
        let much = out < 0.4 ? "soft" : out < 0.75 ? "medium" : "full"
        return "\(named), \(much)"
    }

    private static func distance(_ hue: Double, _ other: OKLab?) -> Double {
        guard let other else { return 360 }
        let theirs = atan2(other.b, other.a) * 180 / .pi
        let apart = abs(hue - theirs).truncatingRemainder(dividingBy: 360)
        return min(apart, 360 - apart)
    }
}

extension Space {
    /// The colours its field shows as points, "#RRGGBB": its gradient's,
    /// its colour of its own, or its plain colour; none for no colour.
    var fieldColours: [String] {
        if let gradient, gradient.usable {
            return Array(gradient.colours.compactMap { OKLab(hex: $0)?.hex }.prefix(SpaceGradient.most))
        }
        if let own { return [ownColour.flatMap(OKLab.init(hex:))?.hex ?? own.hex] }
        guard colour > 0, Spaces.colours.indices.contains(colour),
              let c = NSColor(Spaces.colours[colour]).usingColorSpace(.sRGB) else { return [] }
        return [OKLab(r: c.redComponent, g: c.greenComponent, b: c.blueComponent).hex]
    }
}

// MARK: - the field

/// The field itself (see the top of this file). Every move is made to the
/// space at once, so the window follows too; the list is written once a
/// drag is let go.
struct SpaceColourField: View {
    @ObservedObject var browser: Browser
    let id: UUID
    /// The point the well and the minus act on.
    @Binding var selected: Int
    /// The point being dragged, or the rim's knob (-1).
    @State private var dragging: Int?
    @FocusState private var focused: Int?
    /// A drag's steps, which the field follows (LookDraft).
    @ObservedObject private var draft: LookDraft

    /// The pad's size: the popover's, or Settings' a little larger.
    let size: CGSize

    init(browser: Browser, id: UUID, selected: Binding<Int>, size: CGSize = SpaceColourField.size) {
        self.browser = browser
        self.id = id
        _selected = selected
        draft = browser.lookDraft
        self.size = size
    }

    static let size = CGSize(width: 256, height: 196)
    /// Settings', beside the rest of the picker (SpaceLookPicker.wide).
    static let wideSize = CGSize(width: 272, height: 204)
    /// How far in from the pad's edge the wheel's rim is: the band outside
    /// it is the rim the gradient's knob runs round.
    static let inset: CGFloat = 22
    static let handle: CGFloat = 20
    static let knob: CGFloat = 16
    /// The knob's track: half way through the band.
    static let track: CGFloat = 11
    private static let rimKnob = -1

    private var space: Space { browser.lookSpace(id) }
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let _ = Bench.count("field")
        let shape = RoundedRectangle(cornerRadius: Radius.card, style: .continuous)
        let colours = space.fieldColours
        let gradient = space.gradient.flatMap { $0.usable ? $0 : nil }
        return ZStack(alignment: .topLeading) {
            ground(shape)
            Self.dotted(size)
            if let gradient {
                rimKnob(gradient.angle)
                    .transition(.opacity)
            }
            ForEach(Array(colours.enumerated()), id: \.offset) { at, hex in
                handle(at, hex: hex, of: colours)
                    .transition(.scale(scale: 0.4).combined(with: .opacity))
            }
        }
        .frame(width: size.width, height: size.height)
        .clipShape(shape)
        .overlay(shape.strokeBorder(Palette.hairline, lineWidth: 1).allowsHitTesting(false))
        .contentShape(shape)
        .gesture(drag(colours))
        .animation(dragging == nil ? Motion.settle : nil, value: colours)
        .animation(dragging == nil ? Motion.settle : nil, value: gradient?.angle)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Colour field")
        .accessibilityValue(space.lookName)
    }

    // MARK: drawing

    /// The space's look as the window wears it: the column's ground under
    /// the wash at the space's strength and grain, or the glass's tint.
    private func ground(_ shape: RoundedRectangle) -> some View {
        let glassy = browser.glassy
        let ground: Color = glassy || browser.asCards || browser.standsOnCard ? Palette.frame : Palette.ground
        return ZStack {
            shape.fill(ground)
            if glassy {
                let black = GlassGround.darkLayer(browser.prefs.glassDark, dark: space.windowAppearance.isDark(or: scheme))
                if black > 0 { shape.fill(Color.black.opacity(black)) }
                PickerGlassTint(look: space.look, clear: browser.prefs.glassClear)
            } else {
                SpaceWash(look: space.look)
            }
        }
        .environment(\.washStrength, space.washStrength)
        .environment(\.washGrain, space.washGrain)
        .frame(width: size.width, height: size.height)
        .allowsHitTesting(false)
    }

    /// The wheel, as dots of the colours each place gives, faint over the
    /// wash: grey in the middle, the hues round the rim. Worked out once
    /// for each size of pad.
    @MainActor private static var laidDots: [String: [(CGPoint, Color)]] = [:]

    @MainActor private static func dots(_ size: CGSize) -> [(CGPoint, Color)] {
        let key = "\(size.width)x\(size.height)"
        if let laid = laidDots[key] { return laid }
        var out: [(CGPoint, Color)] = []
        let step: CGFloat = 12
        var y = step / 2
        while y < size.height {
            var x = step / 2
            while x < size.width {
                let unit = place(at: CGPoint(x: x, y: y), in: size)
                let r = (unit.x * unit.x + unit.y * unit.y).squareRoot()
                if r <= 1 {
                    let (red, green, blue) = ColourField.colour(at: unit, lightness: 0.66).srgb
                    out.append((CGPoint(x: x, y: y), Color(.sRGB, red: red, green: green, blue: blue)))
                }
                x += step
            }
            y += step
        }
        laidDots[key] = out
        return out
    }

    /// Boost's pad lays the same wheel under its dots (BoostPad).
    static func dotted(_ size: CGSize) -> some View {
        let dots = dots(size)
        return Canvas { context, _ in
            for (at, colour) in dots {
                let dot = CGRect(x: at.x - 1.25, y: at.y - 1.25, width: 2.5, height: 2.5)
                context.fill(Path(ellipseIn: dot), with: .color(colour))
            }
        }
        .opacity(0.7)
        .frame(width: size.width, height: size.height)
        .allowsHitTesting(false)
    }

    /// A point: its colour on a knob, ringed while it is the chosen one,
    /// lifted while it is carried; the arrows move it and Delete takes it
    /// away, and VoiceOver turns its hue. In three steps, each short, so
    /// the type-checker has a small chain at a time.
    private func handle(_ at: Int, hex: String, of colours: [String]) -> some View {
        let lab = OKLab(hex: hex)?.held ?? OKLab(L: ColourField.lightness, a: 0, b: 0)
        let spot: CGPoint = Self.spot(of: ColourField.place(of: lab), in: size)
        let face: AnyView = AnyView(handleFace(at, lab))
        let keyed: AnyView = AnyView(handleKeys(face, at, of: colours))
        return handleSpoken(keyed, at, lab, of: colours).position(spot)
    }

    private func handleFace(_ at: Int, _ lab: OKLab) -> some View {
        let (r, g, b) = lab.srgb
        let held: Bool = dragging == at
        let keyed: Bool = focused == at
        let ring: Color = keyed ? Palette.ink : at == selected ? Palette.soft : .clear
        let fill = Color(.sRGB, red: r, green: g, blue: b)
        return Circle()
            .fill(fill)
            .frame(width: Self.handle, height: Self.handle)
            .padding(3)
            .elevated(.lift, in: Circle(), fill: Palette.knob)
            .padding(2)
            .overlay(Circle().strokeBorder(ring, lineWidth: keyed ? 2 : 1.5))
            .carriedShadow(held)
            .scaleEffect(held ? 1.12 : 1)
            .animation(Motion.quick, value: held)
    }

    private func handleKeys(_ face: AnyView, _ at: Int, of colours: [String]) -> some View {
        let arrows: Set<KeyEquivalent> = [.leftArrow, .rightArrow, .upArrow, .downArrow]
        let deletes: Set<KeyEquivalent> = [.delete, .deleteForward]
        return face
            .focusable()
            .focused($focused, equals: at)
            .focusEffectDisabled()
            .onChange(of: focused) { _, now in if now == at { selected = at } }
            .onKeyPress(keys: arrows) { press in
                nudge(at, in: colours, by: Self.arrow(press.key))
                return .handled
            }
            .onKeyPress(keys: deletes) { _ in
                remove(at, from: colours)
                return .handled
            }
    }

    private func handleSpoken(_ keyed: AnyView, _ at: Int, _ lab: OKLab, of colours: [String]) -> some View {
        let name: String = "Colour \(at + 1) of \(colours.count)"
        let traits: AccessibilityTraits = at == selected ? .isSelected : []
        return keyed
            .accessibilityElement()
            .accessibilityLabel(name)
            .accessibilityValue(ColourField.describe(lab))
            .accessibilityAddTraits(traits)
            .accessibilityAdjustableAction { direction in
                let step: Double = direction == .increment ? 10 : -10
                retint(at, in: colours, ColourField.turned(lab, by: step))
            }
            .accessibilityAction(named: "More colour") { retint(at, in: colours, ColourField.turned(lab, further: 0.1)) }
            .accessibilityAction(named: "Less colour") { retint(at, in: colours, ColourField.turned(lab, further: -0.1)) }
            .accessibilityAction(named: "Remove") { remove(at, from: colours) }
    }

    /// The knob on the rim, where the gradient runs to, an arrow on it.
    private func rimKnob(_ angle: Double) -> some View {
        let radians = angle * .pi / 180
        let reach = CGSize(width: size.width / 2 - Self.track, height: size.height / 2 - Self.track)
        let spot = CGPoint(x: size.width / 2 + CGFloat(sin(radians)) * reach.width,
                           y: size.height / 2 - CGFloat(cos(radians)) * reach.height)
        let held = dragging == Self.rimKnob
        return Image(systemName: "arrow.up")
            .font(.system(size: 8, weight: .bold))
            .foregroundStyle(Palette.ink)
            .rotationEffect(.degrees(angle))
            .frame(width: Self.knob, height: Self.knob)
            .elevated(.lift, in: Circle(), fill: Palette.knob)
            .scaleEffect(held ? 1.15 : 1)
            .animation(Motion.quick, value: held)
            .accessibilityElement()
            .accessibilityLabel("Direction")
            .accessibilityValue(Self.direction(angle))
            .accessibilityAdjustableAction { way in
                turn(to: (angle / 45).rounded() * 45 + (way == .increment ? 45 : -45), writes: true)
            }
            .help("Drag round the rim to turn the gradient")
            .position(spot)
    }

    // MARK: places

    /// Where on a pad of SIZE a place in the unit disc is.
    static func spot(of place: CGPoint, in size: CGSize) -> CGPoint {
        let reach = CGSize(width: size.width / 2 - inset, height: size.height / 2 - inset)
        return CGPoint(x: size.width / 2 + place.x * reach.width, y: size.height / 2 + place.y * reach.height)
    }

    /// The place in the unit disc a spot on the pad is, unbounded: past the
    /// rim, further than one.
    static func place(at spot: CGPoint, in size: CGSize) -> CGPoint {
        let reach = CGSize(width: size.width / 2 - inset, height: size.height / 2 - inset)
        return CGPoint(x: (spot.x - size.width / 2) / reach.width, y: (spot.y - size.height / 2) / reach.height)
    }

    /// The direction a spot is from the pad's middle, as CSS has angles.
    static func angle(at spot: CGPoint, in size: CGSize) -> Double {
        let reach = CGSize(width: size.width / 2 - track, height: size.height / 2 - track)
        let across = Double((spot.x - size.width / 2) / reach.width)
        let down = Double((spot.y - size.height / 2) / reach.height)
        let turned = atan2(across, -down) * 180 / .pi
        return turned < 0 ? turned + 360 : turned
    }

    /// An angle near one of the eight directions lands on it.
    static func snapped(_ angle: Double) -> Double {
        let nearest = (angle / 45).rounded() * 45
        return abs(nearest - angle) <= 5 ? nearest.truncatingRemainder(dividingBy: 360) : angle
    }

    static func direction(_ angle: Double) -> String {
        // Turned into Int once it is within a turn: an imported space can
        // hold any angle, and one past Int would trap.
        let whole = Int(angle.rounded().truncatingRemainder(dividingBy: 360))
        return SpaceLookPicker.directions.first { Int($0.angle) == whole }?.name ?? "\(whole) degrees"
    }

    private static func arrow(_ key: KeyEquivalent) -> CGPoint {
        switch key {
        case .leftArrow: return CGPoint(x: -0.06, y: 0)
        case .rightArrow: return CGPoint(x: 0.06, y: 0)
        case .upArrow: return CGPoint(x: 0, y: -0.06)
        default: return CGPoint(x: 0, y: 0.06)
        }
    }

    // MARK: changes

    /// A press on a point drags it; on the rim, with a gradient, turns
    /// it; anywhere else on the wheel, takes the chosen point there (or
    /// puts the first one there) and drags it on from there.
    private func drag(_ colours: [String]) -> some Gesture {
        DragGesture(minimumDistance: 0)
            .onChanged { pull in
                if dragging == nil { dragging = grab(pull.startLocation, colours) }
                guard let dragging else { return }
                if dragging == Self.rimKnob {
                    turn(to: Self.snapped(Self.angle(at: pull.location, in: size)), writes: false)
                } else {
                    move(dragging, to: Self.place(at: pull.location, in: size), writes: false)
                }
            }
            .onEnded { _ in
                if dragging != nil { browser.writeSpaces() }
                dragging = nil
            }
    }

    private func grab(_ spot: CGPoint, _ colours: [String]) -> Int {
        let reach = Self.handle / 2 + 6
        let near = colours.indices.map { at -> (Int, CGFloat) in
            let lab = OKLab(hex: colours[at])?.held ?? OKLab(L: ColourField.lightness, a: 0, b: 0)
            let there = Self.spot(of: ColourField.place(of: lab), in: size)
            return (at, hypot(there.x - spot.x, there.y - spot.y))
        }
        if let nearest = near.min(by: { $0.1 < $1.1 }), nearest.1 <= reach {
            selected = nearest.0
            return nearest.0
        }
        let place = Self.place(at: spot, in: size)
        let out = (place.x * place.x + place.y * place.y).squareRoot()
        if out > 1, colours.count >= 2 { return Self.rimKnob }
        if colours.isEmpty {
            selected = 0
            return 0
        }
        return min(max(selected, 0), colours.count - 1)
    }

    private func move(_ at: Int, to place: CGPoint, writes: Bool) {
        var colours = space.fieldColours
        let lightness = colours.indices.contains(at) ? OKLab(hex: colours[at])?.held.L ?? ColourField.lightness : ColourField.lightness
        let hex = ColourField.colour(at: place, lightness: lightness).hex
        if colours.indices.contains(at) { colours[at] = hex } else { colours.append(hex) }
        atOnce { browser.setSpacePoints(id, to: colours, writes: writes) }
    }

    private func nudge(_ at: Int, in colours: [String], by step: CGPoint) {
        guard let lab = OKLab(hex: colours[at])?.held else { return }
        let place = ColourField.place(of: lab)
        move(at, to: ColourField.inside(CGPoint(x: place.x + step.x, y: place.y + step.y)), writes: true)
    }

    private func retint(_ at: Int, in colours: [String], _ colour: OKLab) {
        guard colours.indices.contains(at) else { return }
        var changed = colours
        changed[at] = colour.hex
        browser.setSpacePoints(id, to: changed)
    }

    private func remove(_ at: Int, from colours: [String]) {
        let less = ColourField.removing(at, from: colours)
        guard less.count < colours.count else { return }
        browser.setSpacePoints(id, to: less)
        selected = min(selected, less.count - 1)
    }

    private func turn(to angle: Double, writes: Bool) {
        atOnce { browser.setSpaceAngle(id, to: angle, writes: writes) }
    }
}

// MARK: - the amounts

/// An amount pulled along a track that shows what it does: the grain's
/// specks, the colour coming in for the strength. Lun's slider (Slide)
/// otherwise, its press anywhere on the track, its steps for VoiceOver and
/// the keys; its knob is the field's points' (a knob's white on a lift),
/// so the picker's handles are all one kind.
struct TrackSlide<Track: View>: View {
    @Binding var value: Double
    var editing: (Bool) -> Void = { _ in }
    /// What VoiceOver says the amount is.
    var spoken: (Double) -> String = { "\(Int(($0 * 100).rounded())) percent" }
    /// What the hand is told as it pulls the amount from one place to the
    /// next. Asked for the pull alone: not for the press, which can put the
    /// knob anywhere, nor for VoiceOver's steps or a value set from outside.
    var felt: @MainActor (Double, Double) -> Touch? = { _, _ in nil }
    /// The track's face, given how far along it the knob's middle is.
    @ViewBuilder var track: (CGFloat) -> Track

    @State private var held = false
    /// Where the hand last had it, as it pulled.
    @State private var last: Double?
    @Environment(\.isEnabled) private var enabled

    var body: some View {
        GeometryReader { box in
            let knob = TrackSlides.knob
            let run = max(1, box.size.width - knob)
            let at = Slide.fraction(of: value, in: 0...1)
            ZStack(alignment: .leading) {
                track(knob / 2 + run * at)
                    .frame(width: box.size.width, height: TrackSlides.height)
                    .clipShape(Capsule())
                Color.clear
                    .frame(width: knob, height: knob)
                    .elevated(.lift, in: Circle(), fill: Palette.knob)
                    .scaleEffect(held ? 1.12 : 1)
                    .offset(x: run * at)
            }
            .frame(maxHeight: .infinity)
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0)
                .onChanged { pull in
                    if !held {
                        held = true
                        editing(true)
                    }
                    let now = Self.value(at: pull.location.x, width: box.size.width)
                    if let last, let touch = felt(last, now) { Touch.tap(touch) }
                    last = now
                    value = now
                }
                .onEnded { _ in
                    held = false
                    last = nil
                    editing(false)
                })
        }
        .frame(height: TrackSlides.knob + 4)
        .opacity(enabled ? 1 : 0.4)
        .animation(Motion.quick, value: held)
        .accessibilityElement()
        .accessibilityValue(spoken(value))
        .accessibilityAdjustableAction { direction in
            editing(true)
            value = min(1, max(0, value + (direction == .increment ? 1 : -1) * Slide.step))
            editing(false)
        }
    }

    /// The amount under the pointer at X on a track WIDTH wide, the knob's
    /// middle running from half a knob in to half a knob short of the end.
    static func value(at x: CGFloat, width: CGFloat) -> Double {
        let run = width - TrackSlides.knob
        guard run > 0 else { return 0 }
        return Double(min(1, max(0, (x - TrackSlides.knob / 2) / run)))
    }
}

/// The amounts' tracks and knob, the same for both.
enum TrackSlides {
    static let knob: CGFloat = 16
    static let height: CGFloat = 10
}

extension SpaceStrength {
    /// What the hand is told as it pulls the dial from `was` to `now`: a
    /// strength with a name as the knob lands on it or passes it, and the
    /// dial's top, as far as the colour goes.
    static func felt(from was: Double, to now: Double) -> Touch? {
        let was = SpaceStrength(snapping: was).level, now = SpaceStrength(snapping: now).level
        guard now != was else { return nil }
        if now == most.level { return .latch }
        let met = StrengthStep.allCases.contains { step in
            now > was ? was < step.level && step.level <= now : now <= step.level && step.level < was
        }
        return met ? .notch : nil
    }
}

/// The grain's track: specks that grow coarser from its start to its end,
/// in ink as far as the amount goes and faint past it, so the coarseness
/// is seen on the control as well as in the field above.
struct GrainTrack: View {
    /// How far along the knob's middle is.
    let lit: CGFloat

    /// The specks, along and across the track as fractions: the same
    /// every time.
    fileprivate static let specks: [(x: CGFloat, y: CGFloat)] = {
        var seed: UInt32 = 0x2545F491
        func next() -> CGFloat {
            seed ^= seed << 13; seed ^= seed >> 17; seed ^= seed << 5
            return CGFloat(seed) / CGFloat(UInt32.max)
        }
        return (0..<110).map { _ in (next(), next()) }
    }()

    var body: some View {
        ZStack(alignment: .leading) {
            Palette.fill
            Specks(colour: Palette.faint).equatable()
            Specks(colour: Palette.soft).equatable()
                .mask(alignment: .leading) { Rectangle().frame(width: lit) }
        }
    }

    /// The specks in one colour, drawn once for the track's width: the
    /// knob's move changes the mask over the inked ones, not the specks.
    private struct Specks: View, Equatable {
        let colour: Color

        var body: some View {
            Canvas { context, size in
                for speck in GrainTrack.specks {
                    let x = speck.x * size.width
                    // From a hair to near the track's height, as the grain
                    // grows from fine to coarse.
                    let side: CGFloat = 0.8 + 3.2 * speck.x * speck.x
                    let dot = CGRect(x: x - side / 2, y: speck.y * (size.height - side), width: side, height: side)
                    context.fill(Path(ellipseIn: dot), with: .color(colour))
                }
            }
            .allowsHitTesting(false)
        }
    }
}

/// The strength's track: the space's own colours coming in from almost
/// none to all of them, so the track says what pulling it does. Grey with
/// no colour, when there is nothing to strengthen.
struct StrengthTrack: View, Equatable {
    let look: SpaceLook?

    var body: some View {
        ZStack {
            Palette.fill
            colours
                .mask(LinearGradient(colors: [Color.black.opacity(0.1), Color.black], startPoint: .leading, endPoint: .trailing))
            if look != nil { Named().fill(Palette.ink.opacity(0.3)) }
        }
    }

    /// The strengths with names along the track, where the knob's middle
    /// stands on each: seen where the hand feels them. Not the faintest,
    /// which is the track's own end.
    private struct Named: Shape {
        static let dot: CGFloat = 3

        func path(in rect: CGRect) -> Path {
            var path = Path()
            for step in StrengthStep.allCases where step.level > 0 {
                let x = rect.minX + TrackSlides.knob / 2 + (rect.width - TrackSlides.knob) * step.level
                path.addEllipse(in: CGRect(x: x - Self.dot / 2, y: rect.midY - Self.dot / 2, width: Self.dot, height: Self.dot))
            }
            return path
        }
    }

    @ViewBuilder private var colours: some View {
        switch look {
        case .gradient(let gradient)?:
            LinearGradient(stops: gradient.stops(count: 12), startPoint: .top, endPoint: .bottom)
        case .colour(let at)? where Spaces.colours.indices.contains(at):
            Spaces.colours[at]
        case .own(let lab)?:
            let (r, g, b) = lab.srgb
            Color(.sRGB, red: r, green: g, blue: b)
        default:
            Color.clear
        }
    }
}
