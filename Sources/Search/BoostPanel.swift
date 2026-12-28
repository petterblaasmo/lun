import AppKit
import Observation
import SwiftUI
import UniformTypeIdentifiers

/// Boost for the site in front, laid out as Arc's: its name, a pad for its
/// colour, three square buttons (dark, the colour's finer controls, off for
/// this site), a grid of faces, Size and case, Zap and Code, and Share.
/// Every change is on the page as it is made; there is nothing to save.
///
/// The pad and the faces are what the panel is for. Everything around them
/// is quiet: Lun's grey fills and ink, a control filled in ink only while
/// what it sets is set.
struct BoostPanel: View {
    @ObservedObject var browser: Browser
    let host: String
    @ObservedObject private var styles = SiteStyles.shared
    @ObservedObject private var curtain: Curtain

    /// A colour being dragged on the pad or the sliders: read by those two
    /// alone, so a move draws them and nothing else.
    private var draft: BoostDraft { browser.boostDraft }
    @State private var renaming = false
    @State private var newName = ""
    @FocusState private var naming: Bool

    init(browser: Browser, host: String) {
        self.browser = browser
        self.host = host
        curtain = browser.curtain
    }

    /// The panel's own pages, and the ones it opens.
    enum Section: String, CaseIterable, Identifiable {
        /// The panel; with the colour's finer controls open under its buttons.
        case main, advanced
        case zap, code, share
        var id: String { rawValue }

        var title: String {
            switch self {
            case .main, .advanced: return "Boost"
            case .zap: return "Zap"
            case .code: return "Code"
            case .share: return "Share"
            }
        }

        /// Opened from the panel, with a way back to it.
        var opened: Bool { self == .zap || self == .code || self == .share }
    }

    private var boost: Boost { styles.boost(on: host) }
    private var section: Section { browser.boostSection }

    /// One part of the site's Boost changed, on the page at once. Anything
    /// changed turns it back on.
    private func change(_ edit: (inout Boost) -> Void) {
        var boost = boost
        edit(&boost)
        boost.off = false
        styles.set(boost, on: host)
    }

    var body: some View {
        let _ = Bench.count("boostpanel")
        return VStack(spacing: 0) {
            head
            Group {
                switch section {
                case .main, .advanced: main
                case .zap: ZapList(browser: browser).padding(16)
                case .code: BoostCode(host: host).padding(16)
                case .share:
                    BoostSharePage(file: BoostFile.make(site: host, boost: boost, veils: curtain.veils(on: host))).padding(16)
                }
            }
            .frame(maxWidth: .infinity, alignment: .topLeading)
        }
        .frame(width: section == .zap || section == .code ? BoostPlace.wide : BoostPlace.width)
        .clipShape(RoundedRectangle(cornerRadius: Radius.panel, style: .continuous))
        .elevated(.overlay, in: RoundedRectangle(cornerRadius: Radius.panel, style: .continuous), fill: Palette.ground)
        // Leaving the panel puts the page back the way it was.
        .onHover { inside in
            if !inside { browser.stopPeeking() }
        }
        .onDisappear { draft.tint = nil }
        .animation(Motion.settle, value: section)
    }

    // MARK: - the head

    /// ✕ (or back, on a page it opened), the name with its menu, and reset.
    private var head: some View {
        HStack(spacing: 6) {
            if section.opened {
                Door(icon: "chevron.left", help: "Back") { browser.boostSection = .main }
            } else {
                Door(icon: "xmark", help: "Done   esc") { browser.boosting = nil }
            }
            Spacer(minLength: 0)
            if section.opened {
                Text(section.title)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Palette.ink)
                    .accessibilityAddTraits(.isHeader)
            } else if renaming {
                TextField("Name", text: $newName)
                    .textFieldStyle(.plain)
                    .font(.system(size: 13, weight: .semibold))
                    .multilineTextAlignment(.center)
                    .focused($naming)
                    .frame(maxWidth: 150)
                    .onSubmit(rename)
                    .onChange(of: naming) { _, now in if !now { rename() } }
                    .onExitCommand { renaming = false }
            } else {
                nameMenu
            }
            Spacer(minLength: 0)
            if section.opened {
                Color.clear.frame(width: 26, height: 26)
            } else {
                Door(icon: "arrow.counterclockwise", help: "Reset all edits") {
                    draft.tint = nil
                    styles.set(Boost(name: boost.name), on: host)
                }
                .disabled(boost.worn.isEmpty && !boost.off)
            }
        }
        .padding(.horizontal, 10)
        .frame(height: 46)
        .background(Palette.frame)
        .overlay(alignment: .bottom) { Rectangle().fill(Palette.hairline).frame(height: 1) }
    }

    private var nameMenu: some View {
        Menu {
            Button("Rename…") {
                newName = boost.title(for: host)
                renaming = true
                DispatchQueue.main.async { naming = true }
            }
            let others = styles.hosts.filter { $0 != host }
            if !others.isEmpty {
                Menu("Your Boosts") {
                    ForEach(others, id: \.self) { other in
                        Button("\(styles.boost(on: other).title(for: other)) — \(other)") {
                            if let url = URL(string: "https://\(other)/") { _ = browser.open(url, foreground: true) }
                        }
                    }
                }
            }
            Button("Open a Boost File…", action: openFile)
            Divider()
            Button("Delete This Boost") {
                draft.tint = nil
                styles.remove(on: host)
            }
            .disabled(!styles.byHost.keys.contains(host))
        } label: {
            HStack(spacing: 5) {
                Text(boost.title(for: host))
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Palette.ink)
                    .lineLimit(1)
                Image(systemName: "chevron.down")
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(Palette.muted)
            }
            .padding(.horizontal, 8)
            .frame(height: 26)
            .contentShape(Rectangle())
        }
        .menuStyle(.button)
        // Plain: its menu comes up on the press itself, with nothing to give.
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize()
        .accessibilityLabel("\(boost.title(for: host)), boost menu")
    }

    private func rename() {
        guard renaming else { return }
        renaming = false
        let name = newName.trimmingCharacters(in: .whitespacesAndNewlines)
        var renamed = boost
        renamed.name = name == Boost.siteName(host) ? "" : name
        styles.set(renamed, on: host)
    }

    private func openFile() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [BoostFile.contentType]
        panel.allowsMultipleSelection = false
        guard panel.runModal() == .OK, let url = panel.url else { return }
        browser.receiveBoost(from: url)
    }

    // MARK: - the panel

    private var main: some View {
        VStack(spacing: 0) {
            VStack(spacing: 10) {
                BoostPad(colour: boost.colour, off: boost.off, draft: draft, preview: { styles.preview($0, on: host) }) { tint in
                    change { $0.colour = tint }
                }
                HStack(spacing: 8) {
                    BoostSquare(icon: boost.dark ? "lightbulb.fill" : "lightbulb", on: boost.dark && !boost.off,
                           help: boost.dark ? "Site as it is, light" : "Dark site") { change { $0.dark.toggle() } }
                    BoostSquare(icon: "slider.horizontal.3", on: false, lit: section == .advanced,
                           help: "Colour, finer") { browser.boostSection = section == .advanced ? .main : .advanced }
                    BoostSquare(icon: "nosign", on: boost.off, help: boost.off ? "Turn the boost on" : "Off for this site") {
                        draft.tint = nil
                        var turned = boost
                        turned.off.toggle()
                        styles.set(turned, on: host)
                    }
                    .disabled(boost.isEmpty && curtain.veils(on: host).isEmpty && !boost.off && !styles.styledEverywhere)
                }
                if section == .advanced {
                    BoostFiner(colour: boost.colour, draft: draft, preview: { styles.preview($0, on: host) }) { tint in
                        change { $0.colour = tint }
                    }
                    .transition(.opacity.combined(with: .move(edge: .top)))
                }
                FaceGrid(chosen: boost.font) { face in change { $0.font = $0.font == face ? .site : face } }
                    .opacity(boost.off ? 0.45 : 1)
                HStack(spacing: 8) {
                    BoostKey(title: boost.size == 100 ? "Size" : "\(boost.size)%", on: boost.size != 100 && !boost.off,
                         help: "Text size: \(boost.size)%") { change { $0.size = Boost.nextSize(after: $0.size) } }
                    BoostKey(title: boost.textCase.mark, on: boost.textCase != .none && !boost.off,
                         help: "Case: \(boost.textCase.title)") { change { $0.textCase = $0.textCase.next } }
                        .frame(width: 92)
                }
                BoostLine(title: "Zap", detail: Text(curtain.veils(on: host).isEmpty ? "" : "\(curtain.veils(on: host).count)").monospacedDigit(),
                     help: "What is hidden on this site") { browser.boostSection = .zap }
                BoostLine(title: "Code", detail: Text("{}").font(.system(size: 13, weight: .semibold, design: .monospaced)),
                     strong: !boost.css.isEmpty || styles.styledEverywhere, help: "Your own CSS for this site or every site") { browser.boostSection = .code }
            }
            .padding(16)
            VStack(spacing: 0) {
                Rectangle().fill(Palette.hairline).frame(height: 1)
                BoostShareButton { browser.boostSection = .share }
                    .disabled(boost.isEmpty && curtain.veils(on: host).isEmpty)
                    .padding(16)
            }
            .background(Palette.frame)
        }
    }

    // MARK: - faces

    /// A face as its tile draws it.
    static func sample(_ face: Boost.Face, size: CGFloat) -> Font {
        switch face {
        case .site, .system: return .system(size: size)
        case .rounded: return .system(size: size, design: .rounded)
        case .serif: return .system(size: size, design: .serif)
        case .mono: return .system(size: size - 1, design: .monospaced)
        default: return .custom(face.family ?? face.title, size: size)
        }
    }
}

/// The colour being dragged, for the pad and the sliders to share without
/// the panel around them being drawn again for every move.
@Observable
@MainActor
final class BoostDraft {
    var tint: Tint?
}

// MARK: - the pad

/// The colour pad: a square with a rainbow rim, the colours' wheel faint
/// inside it (the space picker's, ColourField), and two dots. The big one
/// is the colour the site is taken toward: round the pad its hue, out from
/// the middle how much of it. The small dark one, how strongly (out from
/// the middle) and toward which hue its dark parts go (round). A press
/// anywhere takes the big dot there, unless it is on the small one.
struct BoostPad: View {
    let colour: Tint?
    let off: Bool
    let draft: BoostDraft
    /// Each move, on the page and kept nowhere.
    let preview: (Tint?) -> Void
    /// Let go: kept.
    let commit: (Tint?) -> Void

    @State private var carrying: Dot?
    private enum Dot { case big, small }

    static let side: CGFloat = BoostPlace.width - 32
    static let rim: CGFloat = 7
    private static var inner: CGSize { CGSize(width: side - 2 * rim, height: side - 2 * rim) }
    static let big: CGFloat = 38
    static let small: CGFloat = 20

    var body: some View {
        let _ = Bench.count("boostpad")
        let shown = draft.tint ?? colour
        let shape = RoundedRectangle(cornerRadius: 22, style: .continuous)
        return ZStack {
            shape.fill(AngularGradient(colors: Self.hues, center: .center, startAngle: .degrees(-90), endAngle: .degrees(270)))
            ZStack(alignment: .topLeading) {
                Palette.ground
                if let shown {
                    Color(lab: shown.light).opacity(0.10)
                }
                SpaceColourField.dotted(Self.inner)
                    .opacity(0.8)
                if let shown {
                    dot(shown.light, size: Self.big, ring: 3)
                        .position(Self.spot(hue: shown.hue, out: shown.saturation))
                    dot(shown.darkDot, size: Self.small, ring: 2)
                        .position(Self.spot(hue: shown.hue + shown.turn, out: shown.contrast))
                } else {
                    Text("Press to pick a colour")
                        .font(.system(size: 12))
                        .foregroundStyle(Palette.muted)
                        .frame(width: Self.inner.width, height: Self.inner.height)
                        .allowsHitTesting(false)
                }
            }
            .frame(width: Self.inner.width, height: Self.inner.height)
            .clipShape(RoundedRectangle(cornerRadius: 22 - Self.rim, style: .continuous))
            .contentShape(Rectangle())
            .gesture(drag(shown))
        }
        .frame(width: Self.side, height: Self.side)
        .saturation(off ? 0 : 1)
        .opacity(off ? 0.55 : 1)
        .accessibilityElement()
        .accessibilityLabel("Colour pad")
        .accessibilityValue(shown.map { ColourField.describe($0.light) } ?? "The site's own colours")
        .accessibilityAdjustableAction { way in
            var tint = shown ?? Tint.starting(hue: 250, saturation: 0.6)
            tint.hue += way == .increment ? 15 : -15
            commit(tint.kept)
        }
    }

    private func dot(_ lab: OKLab, size: CGFloat, ring: CGFloat) -> some View {
        Circle()
            .fill(Color(lab: lab))
            .frame(width: size, height: size)
            .overlay(Circle().strokeBorder(Color.white, lineWidth: ring))
            .shadow(color: .black.opacity(0.22), radius: 3, y: 1)
            .allowsHitTesting(false)
    }

    /// The pad's hues round its rim: clockwise from the top, as the wheel.
    private static let hues: [Color] = stride(from: 0.0, through: 360.0, by: 15).map { hue in
        let place = CGPoint(x: sin(hue * .pi / 180), y: -cos(hue * .pi / 180))
        return Color(lab: ColourField.colour(at: place, lightness: 0.72))
    }

    /// Where on the pad a hue as far out as `out` is.
    static func spot(hue: Double, out: Double) -> CGPoint {
        let radians = hue * .pi / 180
        let place = CGPoint(x: out * sin(radians), y: -out * cos(radians))
        return SpaceColourField.spot(of: place, in: inner)
    }

    /// The hue and the distance out of a spot on the pad.
    static func reading(_ spot: CGPoint) -> (hue: Double, out: Double) {
        let place = SpaceColourField.place(at: spot, in: inner)
        let out = min(1, Double((place.x * place.x + place.y * place.y).squareRoot()))
        return (ColourField.degrees(place), out)
    }

    private func drag(_ shown: Tint?) -> some Gesture {
        DragGesture(minimumDistance: 0)
            .onChanged { pull in
                var tint = draft.tint ?? shown
                if carrying == nil {
                    if let tint {
                        let small = Self.spot(hue: tint.hue + tint.turn, out: tint.contrast)
                        carrying = hypot(small.x - pull.startLocation.x, small.y - pull.startLocation.y) <= Self.small / 2 + 6 ? .small : .big
                    } else {
                        carrying = .big
                    }
                }
                let (hue, out) = Self.reading(pull.location)
                if tint == nil { tint = Tint.starting(hue: hue, saturation: out) }
                guard var moved = tint else { return }
                if carrying == .small {
                    moved.turn = hue - moved.hue
                    moved.contrast = out
                } else {
                    moved.hue = hue
                    moved.saturation = out
                }
                moved = moved.kept
                guard moved != draft.tint else { return }
                draft.tint = moved
                preview(moved)
            }
            .onEnded { _ in
                carrying = nil
                if let tint = draft.tint { commit(tint) }
                draft.tint = nil
            }
    }
}

/// The colour's finer controls, under the buttons: Zen's three, on Lun's
/// slider. Saturation is the big dot's distance out, Contrast the small
/// one's, Brightness how light the colour is.
struct BoostFiner: View {
    let colour: Tint?
    let draft: BoostDraft
    let preview: (Tint?) -> Void
    let commit: (Tint?) -> Void

    var body: some View {
        let shown = draft.tint ?? colour
        VStack(alignment: .leading, spacing: 8) {
            level("Saturation", \.saturation, shown)
            level("Brightness", \.brightness, shown)
            level("Contrast", \.contrast, shown)
            if colour != nil {
                Quick("The site's own colours", tint: Palette.muted) { commit(nil) }
                    .padding(.top, 2)
            }
        }
        .padding(12)
        .background(Palette.fill, in: RoundedRectangle(cornerRadius: Radius.card, style: .continuous))
    }

    private func level(_ title: String, _ part: WritableKeyPath<Tint, Double>, _ shown: Tint?) -> some View {
        HStack(spacing: 10) {
            Text(title)
                .font(.system(size: 12))
                .foregroundStyle(Palette.ink)
                .frame(width: 72, alignment: .leading)
            Slide(value: Binding(get: { shown?[keyPath: part] ?? 0.5 }, set: { now in
                var tint = draft.tint ?? shown ?? Tint.starting(hue: 250, saturation: 0.6)
                tint[keyPath: part] = now
                tint = tint.kept
                guard tint != draft.tint else { return }
                draft.tint = tint
                preview(tint)
            }), editing: { held in
                guard !held, let tint = draft.tint else { return }
                commit(tint)
                draft.tint = nil
            })
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(title)
    }
}

// MARK: - faces

/// Twenty faces, each tile in its own: four rows of five on a card. The one
/// chosen sits in a grey circle; chosen again, the site has its own back.
struct FaceGrid: View {
    let chosen: Boost.Face
    let pick: (Boost.Face) -> Void

    var body: some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 2), count: 5), spacing: 4) {
            ForEach(Boost.Face.tiles) { face in
                Tile(face: face, chosen: face == chosen) { pick(face) }
            }
        }
        .padding(8)
        .background(Palette.ground, in: RoundedRectangle(cornerRadius: Radius.card, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: Radius.card, style: .continuous).strokeBorder(Palette.hairline, lineWidth: 1))
    }

    private struct Tile: View {
        let face: Boost.Face
        let chosen: Bool
        let pick: () -> Void
        @State private var hovering = false

        var body: some View {
            Button(action: pick) {
                Text("Aa")
                    .font(BoostPanel.sample(face, size: 15))
                    .foregroundStyle(chosen || hovering ? Palette.ink : Palette.soft)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                    .frame(width: 36, height: 36)
                    .background {
                        Circle().fill(chosen ? Palette.fill : hovering ? Palette.chip : .clear)
                    }
                    .contentShape(Circle())
            }
            .buttonStyle(Gives(to: 0.92))
            .hovers($hovering)
            .help(face.title)
            .accessibilityLabel(face.title)
            .accessibilityAddTraits(chosen ? .isSelected : [])
        }
    }
}

// MARK: - controls

/// A square button with one symbol: grey at rest, ink filled while what it
/// sets is set; `lit`, ringed while what it opens is open.
private struct BoostSquare: View {
    let icon: String
    let on: Bool
    var lit = false
    let help: String
    let act: () -> Void
    @State private var hovering = false
    @Environment(\.isEnabled) private var enabled

    var body: some View {
        Button(action: act) {
            Image(systemName: icon)
                .font(.system(size: 15))
                .foregroundStyle(on ? Palette.ground : Palette.ink)
                .frame(maxWidth: .infinity)
                .frame(height: 42)
                .background(on ? Palette.ink : (hovering && enabled ? Palette.fillHover : Palette.fill),
                            in: RoundedRectangle(cornerRadius: Radius.card, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: Radius.card, style: .continuous)
                    .strokeBorder(lit ? Palette.ink : .clear, lineWidth: 1.5))
                .contentShape(RoundedRectangle(cornerRadius: Radius.card, style: .continuous))
        }
        .buttonStyle(Gives(to: 0.95))
        .hovers($hovering)
        .help(help)
        .accessibilityLabel(help)
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}

/// Size and the case toggle: a word on a grey key, ink filled while set.
private struct BoostKey: View {
    let title: String
    let on: Bool
    let help: String
    let act: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: act) {
            Text(title)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(on ? Palette.ground : Palette.ink)
                .monospacedDigit()
                .frame(maxWidth: .infinity)
                .frame(height: 38)
                .background(on ? Palette.ink : (hovering ? Palette.fillHover : Palette.fill),
                            in: RoundedRectangle(cornerRadius: Radius.card, style: .continuous))
                .contentShape(RoundedRectangle(cornerRadius: Radius.card, style: .continuous))
        }
        .buttonStyle(Gives(to: 0.96))
        .hovers($hovering)
        .help(help)
        .accessibilityLabel(help)
    }
}

/// Zap and Code: a row that opens a page of the panel, its name on the
/// left and what it holds on the right.
private struct BoostLine: View {
    let title: String
    let detail: Text
    var strong = false
    let help: String
    let act: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: act) {
            HStack {
                Text(title)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Palette.ink)
                Spacer(minLength: 8)
                detail
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(strong ? Palette.ink : Palette.muted)
            }
            .padding(.horizontal, 14)
            .frame(height: 38)
            .background(hovering ? Palette.fillHover : Palette.fill, in: RoundedRectangle(cornerRadius: Radius.card, style: .continuous))
            .contentShape(RoundedRectangle(cornerRadius: Radius.card, style: .continuous))
        }
        .buttonStyle(Gives(to: 0.97))
        .hovers($hovering)
        .help(help)
    }
}

/// Share, filled in ink: the one filled thing at rest.
private struct BoostShareButton: View {
    let act: () -> Void
    @State private var hovering = false
    @Environment(\.isEnabled) private var enabled

    var body: some View {
        Button(action: act) {
            HStack {
                Text("Share")
                    .font(.system(size: 13, weight: .semibold))
                Spacer(minLength: 8)
                Image(systemName: "square.and.arrow.up")
                    .font(.system(size: 13, weight: .medium))
            }
            .foregroundStyle(Palette.ground)
            .padding(.horizontal, 14)
            .frame(height: 38)
            .background(Palette.ink.opacity(hovering && enabled ? 0.86 : 1), in: RoundedRectangle(cornerRadius: Radius.card, style: .continuous))
            .contentShape(RoundedRectangle(cornerRadius: Radius.card, style: .continuous))
        }
        .buttonStyle(Gives(to: 0.97))
        .hovers($hovering)
        .help("Give this boost to someone as a file")
    }
}

// MARK: - code

/// Code: your own CSS for the site, after the rest of the Boost; or, with
/// Every Site, CSS for every website (#1480), worn before each site's own.
/// Kept a moment after the last key, so a half-typed rule isn't sent to
/// every open page on each letter. A .css file can be read in, as Safari's
/// Style Sheet setting takes one; what it held is then kept here.
struct BoostCode: View {
    let host: String
    @ObservedObject private var styles = SiteStyles.shared
    @State private var everySite = false
    @State private var text = ""
    @State private var pending: DispatchWorkItem?
    @FocusState private var typing: Bool

    /// Where what is typed is kept: the site, or every site.
    private var key: String { everySite ? SiteStyles.everySite : host }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                BoostKey(title: "This Site", on: !everySite, help: "Your own CSS for this site") { scope(false) }
                BoostKey(title: "Every Site", on: everySite, help: "Your own CSS for every site") { scope(true) }
            }
            ZStack(alignment: .topLeading) {
                if text.isEmpty {
                    Text("body { … }")
                        .font(.system(size: 12, design: .monospaced))
                        .foregroundStyle(Palette.muted)
                        .padding(.horizontal, 13)
                        .padding(.vertical, 8)
                        .allowsHitTesting(false)
                }
                TextEditor(text: $text)
                    .font(.system(size: 12, design: .monospaced))
                    .foregroundStyle(Palette.ink)
                    .scrollContentBackground(.hidden)
                    .autocorrectionDisabled()
                    .focused($typing)
                    .padding(8)
            }
            .frame(height: 260)
            .background(Palette.fill, in: RoundedRectangle(cornerRadius: Radius.card, style: .continuous))
            HStack(alignment: .firstTextBaseline) {
                Text(everySite ? "For every page of every site, before each site’s own."
                               : "For every page of this site, after the rest of the boost.")
                    .font(.system(size: 12))
                    .foregroundStyle(Palette.muted)
                Spacer(minLength: 8)
                Button("Open File…", action: openFile)
                    .buttonStyle(Gives(to: 0.94))
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(Palette.ink)
                    .help("Read CSS in from a .css file")
            }
            .padding(.horizontal, 2)
        }
        .onAppear {
            // At what there is: every site's, while this site has none.
            everySite = styles.written(on: host).isEmpty && styles.styledEverywhere
            text = styles.written(on: key)
            typing = true
        }
        .onChange(of: text) { _, now in
            guard now != styles.written(on: key) else { return }
            pending?.cancel()
            let work = DispatchWorkItem { [key] in
                var boost = SiteStyles.shared.boost(on: key)
                boost.css = now
                boost.off = false
                SiteStyles.shared.set(boost, on: key)
            }
            pending = work
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.25, execute: work)
        }
        .onChange(of: styles.written(on: key)) { _, now in
            // Reset, or a change from elsewhere, while the page is up.
            if pending == nil || now.isEmpty, now != text { text = now }
        }
        .onDisappear(perform: settle)
    }

    /// The site's CSS or every site's, what was typed kept first.
    private func scope(_ every: Bool) {
        guard every != everySite else { return }
        settle()
        everySite = every
        text = styles.written(on: key)
        typing = true
    }

    /// A .css file's text into the editor, kept as if typed.
    private func openFile() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [UTType(filenameExtension: "css") ?? .plainText]
        panel.allowsMultipleSelection = false
        guard panel.runModal() == .OK, let url = panel.url,
              let css = try? String(contentsOf: url, encoding: .utf8) else { return }
        text = css
    }

    /// What was typed, kept now rather than in a moment.
    private func settle() {
        guard let work = pending else { return }
        work.cancel()
        pending = nil
        var boost = styles.boost(on: key)
        boost.css = text
        styles.set(boost, on: key)
    }
}

extension Color {
    /// An Oklab colour, as sRGB.
    init(lab: OKLab) {
        let (r, g, b) = lab.srgb
        self.init(.sRGB, red: r, green: g, blue: b)
    }
}

/// Whether a site has a Boost to speak of, for the site controls' button
/// (SiteDoor), which wears a dot for it, and the site card's Boost row,
/// which says what is hidden. Boost had a paintbrush of its own beside the
/// extensions; it opens from the site controls now, as in Arc, and from
/// ⌥⌘B. Only on a website in a tab that keeps things: not on Lun's own
/// pages, a file, or in a private tab.
enum BoostDoor {
    /// The site a tab's Boost is for; nil where there is none to have.
    @MainActor static func host(for tab: Tab?) -> String? {
        guard let tab, tab.isWeb, !tab.shy else { return nil }
        return SiteStyles.host(of: tab.address)
    }

    /// How many things are hidden on a site.
    @MainActor static func count(_ host: String?, curtain: Curtain) -> Int { curtain.veils(on: host).count }

    /// Whether the site is boosted: it has a Boost worn, or something
    /// hidden, and the Boost isn't off.
    @MainActor static func strong(_ host: String?, curtain: Curtain, styles: SiteStyles) -> Bool {
        !styles.isOff(host) && (styles.boosted(host) || count(host, curtain: curtain) > 0)
    }

    /// The count as it is said.
    static func said(_ count: Int) -> String? {
        count <= 0 ? nil : count > 99 ? "99+" : "\(count)"
    }
}
