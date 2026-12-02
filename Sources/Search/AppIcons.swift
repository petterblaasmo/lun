import AppKit
import Combine
import LunIcon
import SwiftUI

// Settings › Appearance › App icon: Lun's other icons, the picker, and
// what puts the chosen one in the Dock.
//
// The drawings are in Sources/LunIcon, shared with the Dock tile plug-in
// (Sources/LunDockTile) that shows the same icon once Lun has quit. Here
// is only what the app does with them: while it runs the Dock shows
// NSApp.applicationIconImage, and Papir hands that back to the system
// (nil), so the bundled Icon Composer icon, and its Dark and Tinted looks,
// return. Each picture is drawn once and kept (AppIconArt); Romfarge is
// drawn again only when the space's colours change, never on its own.

/// Keeps the Dock showing what Settings chose.
@MainActor
final class AppIconKeeper: ObservableObject {
    static let shared = AppIconKeeper()

    /// Romfarge's colours: those of the space the front window is in.
    @Published private(set) var wash: IconWash = .unset

    struct Shown: Equatable {
        let icon: AppIcon
        let wash: IconWash?
    }

    /// What was last put in the Dock, so the same is never put there twice.
    private(set) var shown: Shown?
    /// The picture handed to the Dock; nil while it shows the bundled icon.
    /// AppKit keeps a copy of its own, so this is what can be compared.
    private(set) var docked: NSImage?
    private var chosen: AnyCancellable?
    private var following: AnyCancellable?
    private var drawing: Task<Void, Never>?
    private weak var prefs: Preferences?

    func start(_ prefs: Preferences) {
        guard chosen == nil else { return }
        self.prefs = prefs
        // The front window's space, and its colours: worked out when the
        // window, the space or the list of spaces changes, and passed on
        // only when the colours come out different.
        following = Front.shared.$browser
            .map { browser -> AnyPublisher<IconWash, Never> in
                guard let browser else { return Just(IconWash.unset).eraseToAnyPublisher() }
                return browser.$spaces.combineLatest(browser.$spaceID)
                    .map { spaces, id in AppIconKeeper.wash(for: spaces.first { $0.id == id }) }
                    .eraseToAnyPublisher()
            }
            .switchToLatest()
            .removeDuplicates()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] wash in
                guard let self else { return }
                self.wash = wash
                if self.prefs?.appIcon.live == true { self.show(.romfarge, wash: wash) }
            }
        chosen = prefs.$appIcon
            .removeDuplicates()
            .sink { [weak self] icon in
                guard let self else { return }
                self.show(icon, wash: icon.live ? self.wash : nil)
            }
    }

    /// Puts `icon` in the Dock: Papir at once, as nil; any other once it is
    /// drawn, off the main thread, unless something else was chosen by then.
    func show(_ icon: AppIcon, wash: IconWash?) {
        let next = Shown(icon: icon, wash: wash)
        guard next != shown else { return }
        shown = next
        tell(next)
        drawing?.cancel()
        guard icon != .standard else {
            drawing = nil
            docked = nil
            NSApplication.shared.applicationIconImage = nil
            return
        }
        drawing = Task { [weak self] in
            let image = await Task.detached(priority: .userInitiated) { AppIconArt.dock(icon, wash: wash) }.value
            guard let self, !Task.isCancelled, self.shown == next else { return }
            self.docked = image
            NSApplication.shared.applicationIconImage = image
        }
    }

    /// Until what was chosen last is in the Dock.
    func settled() async { await drawing?.value }

    /// What the Dock tile plug-in reads once Lun has quit: the icon is
    /// Preferences' own key; Romfarge's colours are kept beside it. And a
    /// word to the plug-in of this copy of Lun, should it be listening.
    private func tell(_ shown: Shown) {
        if let wash = shown.wash {
            Store.settings.set(wash.stops.map(\.hex), forKey: AppIconChoice.washKey)
            Store.settings.set(wash.angle, forKey: AppIconChoice.angleKey)
        }
        DistributedNotificationCenter.default().postNotificationName(
            AppIconChoice.changed, object: Bundle.main.bundlePath,
            userInfo: AppIconChoice.values(shown.icon, shown.wash), deliverImmediately: true)
    }

    // MARK: - Romfarge's colours

    /// A space's colour or gradient as Romfarge wears it: mixed in OKLab
    /// as the column's wash is (SpaceGradient.stops, OKLab.along), then
    /// taken towards the paper so the ink mark reads on it, as the
    /// gallery's pastels do. A space with no colour wears the gallery's.
    nonisolated static func wash(for space: Space?) -> IconWash {
        guard let space, let look = space.look else { return .unset }
        let colours: [OKLab]
        var angle = SpaceGradient.defaultAngle
        switch look {
        case .gradient(let gradient):
            colours = gradient.drawn
            angle = gradient.angle
        case .own(let lab):
            colours = [lab.mix(paper, 0.25), lab]
        case .colour(let index):
            guard let plain = NSColor(Spaces.colours[index]).usingColorSpace(.sRGB) else { return .unset }
            let lab = OKLab(r: plain.redComponent, g: plain.greenComponent, b: plain.blueComponent).held
            colours = [lab.mix(paper, 0.25), lab]
        }
        guard !colours.isEmpty else { return .unset }
        let count = colours.count > 1 ? 12 : 1
        let stops = (0..<count).map { step -> IconWash.RGB in
            let t = count > 1 ? Double(step) / Double(count - 1) : 0
            let (r, g, b) = OKLab.along(colours, at: t).mix(paper, towardsPaper).srgb
            return IconWash.RGB(r, g, b)
        }
        return IconWash(stops: stops, angle: angle)
    }

    /// Papir's own colour, #F4EEE6.
    nonisolated private static let paper = OKLab(r: 0xF4 / 255.0, g: 0xEE / 255.0, b: 0xE6 / 255.0)
    /// How far towards it: the gallery's pastels are about 0.86 light.
    nonisolated static let towardsPaper = 0.55
}

// MARK: - pictures

/// One icon drawn at `points`, for the screen it is on: the l alone at 32
/// points and below. Drawn off the main thread the first time, and kept.
struct AppIconPicture: View {
    let icon: AppIcon
    let points: CGFloat
    var wash: IconWash? = nil
    /// The l alone, or the word, whatever the size (the Dock's mock).
    var small: Bool? = nil
    @Environment(\.displayScale) private var scale
    @State private var drawn: CGImage?

    private var pixels: Int { Int((points * scale).rounded()) }
    private var l: Bool { small ?? AppIconArt.small(points: points) }
    private var key: String { "\(icon.rawValue) \(pixels) \(l) \(icon.live ? wash?.stops.map(\.hex).joined() ?? "" : "")" }

    var body: some View {
        let image = drawn ?? AppIconArt.kept(icon, pixels: pixels, small: l, wash: wash)
        ZStack {
            if let image {
                Image(decorative: image, scale: scale)
                    .resizable()
                    .interpolation(.high)
            }
        }
        .frame(width: points, height: points)
        .task(id: key) {
            let (icon, pixels, l, wash) = (icon, pixels, l, wash)
            drawn = await Task.detached(priority: .userInitiated) {
                AppIconArt.image(icon, pixels: pixels, small: l, wash: wash)
            }.value
        }
        .accessibilityHidden(true)
    }
}

// MARK: - the picker

/// Settings' picker: the chosen icon tried at its real sizes and in a Dock,
/// then every icon in its group. A click applies it at once.
struct AppIconPicker: View {
    @ObservedObject var prefs: Preferences
    @ObservedObject private var keeper = AppIconKeeper.shared

    private let columns = [GridItem(.adaptive(minimum: 92, maximum: 112), spacing: 8, alignment: .top)]

    var body: some View {
        VStack(alignment: .leading, spacing: 22) {
            AppIconPreview(icon: prefs.appIcon, wash: keeper.wash)
            ForEach(AppIcon.Group.allCases) { group in
                VStack(alignment: .leading, spacing: 8) {
                    Text(group.title)
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(Palette.muted)
                    LazyVGrid(columns: columns, alignment: .leading, spacing: 8) {
                        ForEach(group.icons) { icon in choice(icon) }
                    }
                }
            }
        }
    }

    private func choice(_ icon: AppIcon) -> some View {
        let on = prefs.appIcon == icon
        return Button {
            withAnimation(Motion.quick) { prefs.appIcon = icon }
        } label: {
            Hovered { hovering in
                VStack(spacing: 2) {
                    AppIconPicture(icon: icon, points: 64, wash: keeper.wash)
                        .padding(.bottom, 4)
                    Text(icon.name)
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(Palette.ink)
                        .lineLimit(1)
                        .minimumScaleFactor(0.9)
                    Text(icon.gloss)
                        .font(.system(size: 12))
                        .foregroundStyle(Palette.muted)
                        .lineLimit(2)
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(.horizontal, 4)
                .padding(.vertical, 8)
                .frame(maxWidth: .infinity, alignment: .top)
                .background(on ? Palette.wash : hovering ? Palette.hover : Color.clear,
                            in: RoundedRectangle(cornerRadius: Radius.card, style: .continuous))
                .overlay {
                    if on {
                        RoundedRectangle(cornerRadius: Radius.card, style: .continuous)
                            .strokeBorder(Palette.ring, lineWidth: 1.5)
                    }
                }
                .contentShape(RoundedRectangle(cornerRadius: Radius.card, style: .continuous))
            }
        }
        .buttonStyle(Gives())
        .accessibilityLabel("\(icon.name), \(icon.gloss)")
        .accessibilityAddTraits(on ? .isSelected : [])
        .help(icon == .standard ? "\(icon.name): the icon Lun comes with" : "\(icon.name): \(icon.gloss)")
    }
}

/// The chosen icon as the gallery's side panel tries it: large, at its
/// real sizes (the l alone at 32 and 16), and in a Dock on a light
/// wallpaper and on a dark one.
struct AppIconPreview: View {
    let icon: AppIcon
    let wash: IconWash

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack(alignment: .center, spacing: 16) {
                AppIconPicture(icon: icon, points: 128, wash: wash)
                VStack(alignment: .leading, spacing: 3) {
                    Text(icon == .standard ? "\(icon.group.title) · as it comes" : icon.group.title)
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(Palette.muted)
                    Text(icon.name)
                        .font(.system(size: 22, weight: .semibold))
                        .foregroundStyle(Palette.ink)
                    Text(icon.gloss)
                        .font(.system(size: 13))
                        .foregroundStyle(Palette.muted)
                }
            }
            VStack(alignment: .leading, spacing: 8) {
                caption("Actual size, points")
                HStack(alignment: .bottom, spacing: 16) {
                    ForEach([128, 64, 32, 16], id: \.self) { points in
                        VStack(spacing: 6) {
                            AppIconPicture(icon: icon, points: CGFloat(points), wash: wash)
                            caption(points <= 32 ? "\(points) · l" : "\(points)")
                        }
                    }
                }
            }
            VStack(alignment: .leading, spacing: 8) {
                caption("In the Dock")
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 10) { DockMock(icon: icon, wash: wash, dark: false); DockMock(icon: icon, wash: wash, dark: true) }
                    VStack(alignment: .leading, spacing: 10) { DockMock(icon: icon, wash: wash, dark: false); DockMock(icon: icon, wash: wash, dark: true) }
                }
            }
        }
    }

    private func caption(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 12).monospacedDigit())
            .foregroundStyle(Palette.muted)
    }
}

/// A Dock on a wallpaper: placeholder apps either side of Lun and the dot
/// that says it is running, at the Dock's own sizes.
struct DockMock: View {
    let icon: AppIcon
    let wash: IconWash
    let dark: Bool

    /// The gallery's wallpapers, light and dark, and its stand-in apps.
    private var wall: [Color] {
        dark ? [Color(red: 0x14 / 255, green: 0x1B / 255, blue: 0x30 / 255), Color(red: 0x2E / 255, green: 0x21 / 255, blue: 0x40 / 255),
                Color(red: 0x3A / 255, green: 0x22 / 255, blue: 0x32 / 255)]
            : [Color(red: 0xC9 / 255, green: 0xDC / 255, blue: 0xF0 / 255), Color(red: 0xF1 / 255, green: 0xDF / 255, blue: 0xCF / 255),
               Color(red: 0xE9 / 255, green: 0xC9 / 255, blue: 0xC2 / 255)]
    }
    private static let apps: [Color] = [Color(red: 0x5B / 255, green: 0x8D / 255, blue: 0xEF / 255), Color(red: 0xE7 / 255, green: 0xE2 / 255, blue: 0xD8 / 255),
                                        Color(red: 0x34 / 255, green: 0x34 / 255, blue: 0x3A / 255), Color(red: 0x7B / 255, green: 0xC6 / 255, blue: 0x8E / 255),
                                        Color(red: 0xF0 / 255, green: 0xA3 / 255, blue: 0x5E / 255)]

    var body: some View {
        HStack(alignment: .bottom, spacing: 6) {
            ForEach(0..<3, id: \.self) { app($0) }
            ZStack(alignment: .bottom) {
                AppIconPicture(icon: icon, points: 48, wash: wash, small: false)
                Circle()
                    .fill(dark ? Color.white.opacity(0.75) : Color.black.opacity(0.55))
                    .frame(width: 4, height: 4)
                    .offset(y: 5)
            }
            ForEach(3..<5, id: \.self) { app($0) }
        }
        .padding(6)
        .background(dark ? Color(red: 40 / 255, green: 40 / 255, blue: 48 / 255).opacity(0.5) : Color.white.opacity(0.42),
                    in: RoundedRectangle(cornerRadius: Radius.panel, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: Radius.panel, style: .continuous)
            .strokeBorder(Color.white.opacity(dark ? 0.12 : 0.6), lineWidth: 1))
        .padding(.top, 46)
        .padding([.horizontal, .bottom], 10)
        .frame(maxWidth: .infinity)
        .background(LinearGradient(stops: [.init(color: wall[0], location: 0), .init(color: wall[1], location: 0.6), .init(color: wall[2], location: 1)],
                                   startPoint: .topLeading, endPoint: .bottomTrailing),
                    in: RoundedRectangle(cornerRadius: Radius.float, style: .continuous))
        .environment(\.colorScheme, dark ? .dark : .light)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(icon.name) in the Dock, on a \(dark ? "dark" : "light") wallpaper")
    }

    private func app(_ index: Int) -> some View {
        RoundedRectangle(cornerRadius: Radius.card, style: .continuous)
            .fill(Self.apps[index])
            .frame(width: 40, height: 40)
            .overlay(Circle().fill(Color.white.opacity(0.55)).padding(11))
    }
}
