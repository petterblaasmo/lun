import SwiftUI

/// Boost for the site in front: its colour, its font, what is hidden on it,
/// and your own CSS. Every change is on the page as it is made; there is
/// nothing to save. Reset takes the colour, font and CSS off; what is
/// hidden stays until it is put back, one by one or all at once.
struct BoostPanel: View {
    @ObservedObject var browser: Browser
    let host: String
    @ObservedObject private var styles = SiteStyles.shared

    @State private var text = ""
    @State private var pending: DispatchWorkItem?
    @FocusState private var typing: Bool

    init(browser: Browser, host: String) {
        self.browser = browser
        self.host = host
    }

    enum Section: String, CaseIterable, Identifiable {
        case colour, font, zap, css
        var id: String { rawValue }
        var title: String {
            switch self {
            case .colour: return "Colour"
            case .font: return "Font"
            case .zap: return "Zap"
            case .css: return "CSS"
            }
        }
    }

    private var boost: Boost { styles.boost(on: host) }

    /// One part of the site's Boost changed, on the page at once.
    private func change(_ edit: (inout Boost) -> Void) {
        var boost = boost
        edit(&boost)
        styles.set(boost, on: host)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            head
                .padding(.horizontal, 20)
                .padding(.top, 16)
            Segmented(options: Section.allCases.map { ($0, $0.title) },
                      selection: Binding(get: { browser.boostSection }, set: { browser.boostSection = $0 }), wide: true)
                .padding(.horizontal, 20)
                .padding(.top, 14)
            Group {
                switch browser.boostSection {
                case .colour: colour
                case .font: font
                case .zap: ZapList(browser: browser)
                case .css: css
                }
            }
            .padding(.horizontal, 20)
            .padding(.top, 16)
            .padding(.bottom, 18)
            .frame(maxWidth: .infinity, alignment: .leading)
            Rectangle().fill(Palette.hairline).frame(height: 1)
            foot
                .padding(.horizontal, 20)
                .padding(.vertical, 12)
        }
        .frame(width: BoostPlace.width, alignment: .leading)
        .clipShape(RoundedRectangle(cornerRadius: Radius.panel, style: .continuous))
        .elevated(.overlay, in: RoundedRectangle(cornerRadius: Radius.panel, style: .continuous), fill: Palette.ground)
        // Leaving the panel puts the page back the way it was.
        .onHover { inside in
            if !inside { browser.stopPeeking() }
        }
        .onAppear { text = styles.written(on: host) }
        .onChange(of: text) { _, now in
            // A moment after the last key, so a half-typed rule isn't sent
            // to every open page of the site on each letter.
            guard now != styles.written(on: host) else { return }
            pending?.cancel()
            let work = DispatchWorkItem { [host] in SiteStyles.shared.set(now, on: host) }
            pending = work
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.25, execute: work)
        }
        .onChange(of: styles.written(on: host)) { _, now in
            // Reset, or a change from elsewhere, while the panel is up.
            if pending == nil || now.isEmpty, now != text { text = now }
        }
        .onDisappear(perform: settle)
        .animation(Motion.settle, value: browser.boostSection)
    }

    // MARK: - parts

    private var head: some View {
        HStack(alignment: .top, spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Boost")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(Palette.eyebrow)
                Text(host)
                    .font(.system(size: 22, weight: .bold))
                    .kerning(-0.6)
                    .foregroundStyle(Palette.ink)
                    .lineLimit(1)
                    .truncationMode(.head)
                    .accessibilityAddTraits(.isHeader)
            }
            Spacer(minLength: 0)
            Door(icon: "xmark", help: "Done   esc", act: close)
        }
    }

    private var foot: some View {
        HStack(spacing: 8) {
            Pill("Reset this site") {
                pending?.cancel()
                pending = nil
                text = ""
                styles.remove(on: host)
            }
            .disabled(boost.isEmpty)
            .help("Takes this site's colour, font and CSS off. What is hidden stays.")
            Spacer(minLength: 0)
            Pill("Done", filled: true, action: close)
        }
    }

    private var colour: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 0) {
                Swatch(hex: nil, name: "None", chosen: boost.tint == nil) { change { $0.tint = nil } }
                ForEach(Boost.tints, id: \.self) { name in
                    Spacer(minLength: 0)
                    Swatch(hex: Boost.swatch(name), name: name, chosen: boost.tint == name) { change { $0.tint = name } }
                }
            }
            Level(title: "Brightness", value: Binding(get: { boost.brightness }, set: { now in change { $0.brightness = now } }))
            Level(title: "Contrast", value: Binding(get: { boost.contrast }, set: { now in change { $0.contrast = now } }))
        }
    }

    private var font: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 6) {
                ForEach(Boost.Face.allCases) { face in
                    FaceTile(face: face, chosen: boost.font == face) { change { $0.font = face } }
                }
            }
            HStack(spacing: 12) {
                Text("Text size")
                    .font(.system(size: 13))
                    .foregroundStyle(Palette.ink)
                Spacer(minLength: 0)
                Steps(stops: Boost.sizes.map(Double.init),
                      value: Binding(get: { Double(boost.size) }, set: { now in change { $0.size = Int(now.rounded()) } }),
                      home: 0, label: { "\(Boost.percent(Int($0.rounded())))%" })
                    .fixedSize()
            }
        }
    }

    private var css: some View {
        VStack(alignment: .leading, spacing: 8) {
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
            .frame(height: 190)
            .background(Palette.fill, in: RoundedRectangle(cornerRadius: Radius.card, style: .continuous))
            Text("For every page of this site, after the rest of Boost.")
                .font(.system(size: 12))
                .foregroundStyle(Palette.muted)
                .padding(.leading, 2)
        }
        .onAppear { typing = true }
    }

    /// What was typed, kept now rather than in a moment.
    private func settle() {
        guard let work = pending else { return }
        work.cancel()
        pending = nil
        styles.set(text, on: host)
    }

    private func close() {
        settle()
        browser.boosting = nil
    }

    // MARK: - controls

    /// A tint to press: the space colour, ringed in ink when it is the one.
    /// None is the ground with a stroke through it.
    private struct Swatch: View {
        let hex: String?
        let name: String
        let chosen: Bool
        let pick: () -> Void
        @State private var hovering = false

        var body: some View {
            Button(action: pick) {
                ZStack {
                    if let hex {
                        Circle().fill(Color(hex: hex))
                    } else {
                        Circle().strokeBorder(Palette.faint, lineWidth: 1)
                        Rectangle().fill(Palette.muted).frame(width: 1, height: 16).rotationEffect(.degrees(45))
                    }
                }
                .frame(width: 22, height: 22)
                .padding(3)
                .overlay {
                    Circle().strokeBorder(chosen ? Palette.ink : hovering ? Palette.faint : .clear, lineWidth: 1.5)
                }
                .contentShape(Circle())
            }
            .buttonStyle(Gives(to: 0.92))
            .hovers($hovering)
            .help(name)
            .accessibilityLabel(name)
            .accessibilityAddTraits(chosen ? .isSelected : [])
        }
    }

    /// Brightness or contrast: its name, Lun's slider, and the amount. A
    /// double-click on the amount puts it back.
    private struct Level: View {
        let title: String
        @Binding var value: Double

        var body: some View {
            HStack(spacing: 12) {
                Text(title)
                    .font(.system(size: 13))
                    .foregroundStyle(Palette.ink)
                    .frame(width: 76, alignment: .leading)
                Slide(value: $value, range: Boost.levels)
                Text(value == 1 ? "—" : "\(Int((value * 100).rounded()))%")
                    .font(.system(size: 12))
                    .monospacedDigit()
                    .foregroundStyle(Palette.muted)
                    .frame(width: 38, alignment: .trailing)
                    .contentShape(Rectangle())
                    .onTapGesture(count: 2) { value = 1 }
                    .help("Double-click to put back")
            }
            .accessibilityElement(children: .combine)
            .accessibilityLabel(title)
        }
    }

    /// A face to press, shown in itself.
    private struct FaceTile: View {
        let face: Boost.Face
        let chosen: Bool
        let pick: () -> Void
        @State private var hovering = false

        private var sample: Font {
            switch face {
            case .site, .system: return .system(size: 17, weight: .medium)
            case .serif: return .system(size: 17, weight: .medium, design: .serif)
            case .rounded: return .system(size: 17, weight: .medium, design: .rounded)
            case .mono: return .system(size: 16, weight: .medium, design: .monospaced)
            }
        }

        var body: some View {
            Button(action: pick) {
                VStack(spacing: 4) {
                    Text(face == .site ? "—" : "Aa")
                        .font(sample)
                        .foregroundStyle(Palette.ink)
                        .frame(height: 22)
                    Text(face.title)
                        .font(.system(size: 11))
                        .foregroundStyle(chosen || hovering ? Palette.ink : Palette.muted)
                        .lineLimit(1)
                }
                .frame(maxWidth: .infinity)
                .frame(height: 56)
                .background {
                    if chosen {
                        Color.clear.elevated(.lift, in: RoundedRectangle(cornerRadius: Radius.card, style: .continuous), fill: Palette.knob)
                    } else {
                        RoundedRectangle(cornerRadius: Radius.card, style: .continuous).fill(hovering ? Palette.fillHover : Palette.fill)
                    }
                }
                .contentShape(RoundedRectangle(cornerRadius: Radius.card, style: .continuous))
            }
            .buttonStyle(Gives(to: 0.96))
            .hovers($hovering)
            .help(face.title)
            .accessibilityLabel(face.title)
            .accessibilityAddTraits(chosen ? .isSelected : [])
        }
    }
}

/// Boost's button, in the row with the pinned extensions and the puzzle.
/// Quiet at rest, as every door is; drawn in ink, filled, once the site has
/// a Boost or something hidden, with the count of what is hidden on it.
/// Only on a website in a tab that keeps things: not on Lun's own pages, a
/// file, or in a private tab.
struct BoostDoor: View {
    @ObservedObject var browser: Browser

    var body: some View {
        if let tab = browser.active {
            Shown(browser: browser, tab: tab, curtain: browser.curtain, styles: .shared)
        }
    }

    /// The site a tab's Boost is for; nil where there is none to have.
    @MainActor static func host(for tab: Tab?) -> String? {
        guard let tab, tab.isWeb, !tab.shy else { return nil }
        return SiteStyles.host(of: tab.address)
    }

    /// How many things are hidden on a site.
    @MainActor static func count(_ host: String?, curtain: Curtain) -> Int { curtain.veils(on: host).count }

    /// Whether the button stands out: the site has a Boost, or something hidden.
    @MainActor static func strong(_ host: String?, curtain: Curtain, styles: SiteStyles) -> Bool {
        styles.boosted(host) || count(host, curtain: curtain) > 0
    }

    /// The count as the button wears it.
    static func said(_ count: Int) -> String? {
        count <= 0 ? nil : count > 99 ? "99+" : "\(count)"
    }

    private struct Shown: View {
        @ObservedObject var browser: Browser
        @ObservedObject var tab: Tab
        @ObservedObject var curtain: Curtain
        @ObservedObject var styles: SiteStyles

        var body: some View {
            if let host = BoostDoor.host(for: tab) {
                let strong = BoostDoor.strong(host, curtain: curtain, styles: styles)
                let count = BoostDoor.count(host, curtain: curtain)
                Door(icon: strong ? "paintbrush.fill" : "paintbrush", on: browser.boosting != nil, help: "Boost This Site",
                     shortcut: "view.style", strong: strong) {
                    browser.toggleBoost()
                }
                .overlay(alignment: .bottomTrailing) {
                    if let said = BoostDoor.said(count) {
                        // In the button's corner, off the brush, ringed in
                        // the ground so it stands clear of it.
                        Text(said)
                            .font(.system(size: 8, weight: .bold).monospacedDigit())
                            .foregroundStyle(Palette.ground)
                            .lineLimit(1)
                            .fixedSize()
                            .padding(.horizontal, 2.5)
                            .frame(minWidth: 11, minHeight: 11)
                            .background(Capsule().fill(Palette.ink))
                            .background(Capsule().fill(Palette.ground).padding(-1.5))
                            .offset(x: 2, y: 2)
                            .allowsHitTesting(false)
                            .accessibilityLabel(Text("\(count) hidden"))
                    }
                }
            }
        }
    }
}
