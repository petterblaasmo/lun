import AppKit
import SwiftUI

// Developer Mode's status line (DevMode.swift), under a page whose site is
// in it: quiet, in the window's own colours, so it reads as the window's
// foot rather than a bar over the page. The site, the page's size and
// zoom, the console's errors and the failed requests since the page last
// loaded (as its dev tab's recorder has them, DevTabRecorder, for a site on
// this Mac), in red only while there are any; and the tools the floating
// bar had: the inspector ⌥⌘I opens, a reload that skips the cache, the cache
// kept off for the site's reloads, and × to turn Developer Mode off for the
// site.
//
// It takes a line of the window rather than floating over the page, as the
// Lab's does: the stage makes the page that much shorter (PaneStage), so
// nothing of the page is under the line, and the page's corners stand on
// the line's colour.

/// The status line in the room the stage left under a page whose site is
/// in Developer Mode (PaneStage.footed), the page's rounded foot standing
/// on it rather than on the window.
struct DevFoot: View {
    /// What the stage takes from a page for it: the line, and the panel
    /// over it while that is open (DevPanel); and a coding agent's line,
    /// while one works in this tab of yours (AgentYourLine).
    @MainActor
    static func room(_ tab: Tab) -> CGFloat {
        let mode = DevMode.shared
        let dev = mode.isOn(tab) ? DevStatusLine.height + (mode.panel(for: tab) != nil ? DevPanel.height : 0) : 0
        return dev + (AgentControl.shared.lined.contains(tab.id) ? AgentYourLine.height : 0)
    }

    /// Whether a tab's page has a foot at all: its site in Developer Mode,
    /// or an agent working in it.
    @MainActor
    static func footed(_ tab: Tab) -> Bool { DevMode.shared.isOn(tab) || AgentControl.shared.lined.contains(tab.id) }

    let browser: Browser
    @ObservedObject var tab: Tab
    /// Where the page is on the stage, from its top left.
    let page: CGRect
    /// The page's corners, as a card on the window's frame (see CardEdge).
    let corner: CGFloat
    @ObservedObject private var mode = DevMode.shared
    /// For Settings' switch for local sites.
    @ObservedObject private var prefs = Shared.prefs
    @ObservedObject private var agents = AgentControl.shared
    @ObservedObject private var asks = AgentAsk.shared
    @Environment(\.spaceTint) private var tint

    var body: some View {
        let dev = mode.isOn(tab)
        let agent = agents.lineSession(for: tab)
        // As the stage decides it: a page of the web on screen here, tall
        // enough to spare the line.
        if dev || agent != nil, tab.isWeb, !tab.asleep, !tab.floating, page.height > DevStatusLine.height * 3 {
            VStack(spacing: 0) {
                // The page's corners stand on what is right under it.
                ZStack {
                    PageFoot(corner: corner)
                        .fill(agent == nil && mode.panel(for: tab) != nil ? LabColours.raised : Palette.ground,
                              style: FillStyle(eoFill: true))
                    if agent != nil {
                        PageFoot(corner: corner)
                            .fill(AgentYourLine.wash(tint, asking: asks.question(for: tab) != nil), style: FillStyle(eoFill: true))
                    }
                }
                    .frame(height: corner)
                    .clipped()
                    .allowsHitTesting(false)
                VStack(spacing: 0) {
                    if let agent {
                        AgentYourLine(tab: tab, session: agent, ruled: false)
                            .frame(height: AgentYourLine.height)
                    }
                    if dev {
                        if let kind = mode.panel(for: tab) {
                            DevPanelView(tab: tab, kind: kind, ruled: agent != nil)
                                .frame(height: DevPanel.height)
                        }
                        DevStatusLine(browser: browser, tab: tab, viewport: page.size, corner: corner,
                                      ruled: agent != nil || mode.panel(for: tab) != nil)
                            .frame(height: DevStatusLine.height)
                    }
                }
                .clipShape(UnevenRoundedRectangle(bottomLeadingRadius: corner, bottomTrailingRadius: corner,
                                                  style: .continuous))
            }
            // The first piece's hairline goes round the page's corners
            // with it: straight across, it cut what they stand on off from
            // the rest of the foot.
            .overlay(alignment: .top) {
                PageFootEdge(corner: corner)
                    .fill(agent == nil && mode.panel(for: tab) != nil ? LabColours.line : Palette.hairline,
                          style: FillStyle(eoFill: true))
                    .frame(height: corner + PageFootEdge.width)
                    .clipped()
                    .allowsHitTesting(false)
            }
            .frame(width: page.width)
            .offset(x: page.minX, y: page.maxY - corner)
            .transition(.opacity)
        }
    }
}

/// What a page's rounded foot leaves of the strip it stands on: its two
/// corners, filled even-odd, the page's own shape taken out.
private struct PageFoot: Shape {
    let corner: CGFloat

    func path(in rect: CGRect) -> Path {
        var path = Path(rect)
        path.addPath(UnevenRoundedRectangle(bottomLeadingRadius: corner, bottomTrailingRadius: corner, style: .continuous)
            .path(in: CGRect(x: rect.minX, y: rect.maxY - corner * 2, width: rect.width, height: corner * 2)))
        return path
    }
}

/// A hairline along the outside of a page's rounded foot: the page's shape
/// taken out of the same one a hairline larger, filled even-odd. Straight
/// across for a page without corners.
private struct PageFootEdge: Shape {
    static let width: CGFloat = 1
    let corner: CGFloat

    func path(in rect: CGRect) -> Path {
        func foot(out: CGFloat) -> Path {
            let radius = corner > 0 ? corner + out : 0
            return UnevenRoundedRectangle(bottomLeadingRadius: radius, bottomTrailingRadius: radius, style: .continuous)
                .path(in: CGRect(x: rect.minX - out, y: rect.minY - corner * 2,
                                 width: rect.width + out * 2, height: corner * 3 + out))
        }
        var path = foot(out: Self.width)
        path.addPath(foot(out: 0))
        return path
    }
}

/// What the line counts, for a page with a recorder: quiet, in the
/// window's own colours, the numbers that matter in ink and a problem in
/// red only while there is one.
struct DevStatusLine: View {
    static let height: CGFloat = 26

    let browser: Browser
    @ObservedObject var tab: Tab
    let viewport: CGSize
    let corner: CGFloat
    /// A hairline over it; not right under a page, which has its own (DevFoot).
    var ruled = true
    /// The counts to draw at once, for a picture of the line.
    var shown: LabTally?
    @ObservedObject private var mode = DevMode.shared
    /// For the hammer's name, which a package installed or removed changes.
    @ObservedObject private var packages = DevToolsPackages.shared
    @State private var tally: LabTally?
    @State private var width: CGFloat = 0

    var body: some View {
        HStack(spacing: 12) {
            HStack(spacing: 8) {
                DevChip()
                if width >= 860, let url = tab.pageAddress {
                    // The whole address, selectable to copy a part of it.
                    Text(url.absoluteString)
                        .font(.system(size: 11.5, design: .monospaced))
                        .foregroundStyle(Palette.muted)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .textSelection(.enabled)
                        .frame(maxWidth: 360, alignment: .leading)
                }
            }
            .layoutPriority(-1)
            if width >= 640, viewport.width > 0 {
                // A device's size where one is picked, as the stage lays it
                // out (DevEmulation), no larger than the room.
                let size = mode.emulation(for: tab).size.map {
                    CGSize(width: min($0.width, viewport.width), height: min($0.height, viewport.height))
                } ?? viewport
                Text(verbatim: "\(Int(size.width))×\(Int(size.height)) · \(Int((tab.zoom * 100).rounded()))%")
                    .fixedSize()
                    .help("The page's size, and its zoom")
            }
            if let tally = shown ?? tally {
                // Each opens the panel at its own (DevPanel).
                opens(.console) {
                    Text(verbatim: tally.errors == 0 ? "No errors" : tally.errors == 1 ? "1 error" : "\(tally.errors) errors")
                        .foregroundStyle(tally.errors == 0 ? Palette.muted : Color(nsColor: Palette.NS.unsafe))
                        .fontWeight(tally.errors == 0 ? .regular : .medium)
                }
                opens(.network) {
                    Text(verbatim: tally.failed == 0
                         ? (tally.total == 1 ? "1 request" : "\(tally.total) requests")
                         : "\(tally.failed) of \(tally.total) failed")
                        .foregroundStyle(tally.failed == 0 ? Palette.muted : Color(nsColor: Palette.NS.unsafe))
                        .fontWeight(tally.failed == 0 ? .regular : .medium)
                }
            }
            Spacer(minLength: 0)
            if width >= 480 { DevEmulationMenus(tab: tab) }
            tools
        }
        .font(.system(size: 11.5).monospacedDigit())
        .foregroundStyle(Palette.muted)
        .lineLimit(1)
        .padding(.leading, 8 + corner / 3)
        .padding(.trailing, 4 + corner / 3)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Palette.ground)
        .overlay(alignment: .top) { if ruled { Palette.hairline.frame(height: 1) } }
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
        .task(id: tab.id) { await count() }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Developer Mode")
    }

    private var tools: some View {
        let url = tab.pageAddress
        let noCache = mode.skipsCache(url)
        return HStack(spacing: 0) {
            tool("hammer", packages.inspectorTitle, keys: "view.inspector") { browser.toggleInspector() }
            tool("arrow.clockwise", "Reload Ignoring Cache", keys: "view.reloadOrigin") { tab.reload(fromOrigin: true) }
            tool(noCache ? "externaldrive.fill.badge.xmark" : "externaldrive.badge.xmark",
                 noCache ? "Turn Cache Back On for This Site's Reloads" : "Turn Cache Off for This Site's Reloads", on: noCache) {
                mode.setSkipsCache(!noCache, for: url)
            }
            tool("xmark", "Turn Off Developer Mode for This Site", keys: "view.developerMode") {
                mode.set(false, for: url, shy: tab.shy)
            }
        }
        .fixedSize()
    }

    /// One of the line's tools, as the window's other small buttons are.
    private func tool(_ symbol: String, _ help: String, keys: String? = nil, on: Bool = false,
                      _ act: @escaping () -> Void) -> some View {
        IconButton(symbol, label: help, glyph: 10.5, size: 22, hit: 24, on: on, tip: "", action: act)
            .shortcutHelp(help, keys)
    }

    /// A count that opens the panel at `kind`, or closes it there.
    private func opens(_ kind: DevPanel.Kind, _ label: () -> some View) -> some View {
        let open = mode.panel(for: tab) == kind
        return Button { mode.show(open ? nil : kind, for: tab) } label: {
            label()
                .padding(.horizontal, 6)
                .padding(.vertical, 2)
                .background(RoundedRectangle(cornerRadius: Radius.control, style: .continuous)
                    .fill(open ? Palette.fill : .clear))
                .contentShape(Rectangle())
        }
        .buttonStyle(Gives())
        .padding(.horizontal, -6)
        .help(open ? "Close the panel" : "Show \(kind.title)")
    }

    /// The recorder's counts, each second the line is up: nothing for a page
    /// with none (a site elsewhere, or Web Inspector already open on it).
    private func count() async {
        tally = nil
        while !Task.isCancelled {
            tally = await withCheckedContinuation { done in
                DevTabRecorder.shared.tally(tab) { done.resume(returning: $0) }
            }
            try? await Task.sleep(nanoseconds: 1_000_000_000)
        }
    }
}

/// "dev": a site in Developer Mode, in the status line, as the Agent Lab
/// marks one.
struct DevChip: View {
    /// On the Lab's dark line, rather than the window's own field.
    var dark = false

    var body: some View {
        Text("dev")
            .font(.system(size: 11.5, weight: .medium))
            .foregroundStyle(dark ? LabColours.text : Palette.ink)
            .padding(.horizontal, 6)
            .padding(.vertical, 1)
            .background(RoundedRectangle(cornerRadius: 5, style: .continuous)
                .fill(LabColours.agent.opacity(dark ? 0.3 : 0.18)))
            .fixedSize()
            .help("Developer Mode: a site on this Mac, or one you turned it on for")
            .accessibilityLabel("Developer Mode")
    }
}

/// A site in Developer Mode, in the address field: the code symbol in the
/// field's muted ink, as small as the not-secure mark on its other side.
struct DevMark: View {
    @Environment(\.greys) private var greys

    var body: some View {
        Image(systemName: "chevron.left.forwardslash.chevron.right")
            .font(.system(size: 11, weight: .medium))
            .foregroundStyle(greys.muted)
            .fixedSize()
            .help("Developer Mode: a site on this Mac, or one you turned it on for")
            .accessibilityLabel("Developer Mode")
    }
}

/// Which of the address field's empty rooms holds the dev mark at rest:
/// the last one, so it sits at the field's end, never in its middle. The
/// room is a button's that waits for the pointer, so under the pointer the
/// mark gives way to it and the address shows whole.
enum DevMarkSlot {
    case none
    /// Site Settings' (SiteDoor), when nothing comes after it.
    case door
    /// The puzzle's (ExtensionButtons), when the extensions are beside the
    /// address: the room just before the pinned ones, or the very end.
    case puzzle
}

extension DevMarkSlot {
    /// Whether the column's address ends in the puzzle: the extensions
    /// beside it, the puzzle not hidden, on a macOS with extensions.
    static func puzzleEnds(atAddress: Bool, hidden: Bool) -> Bool {
        guard atAddress, !hidden else { return false }
        if #available(macOS 15.4, *) { return true }
        return false
    }
}

private struct DevMarkSlotKey: EnvironmentKey {
    static let defaultValue = DevMarkSlot.none
}

/// Whether the puzzle is the last room in the address's row (Side.swift).
private struct PuzzleEndsAddressKey: EnvironmentKey {
    static let defaultValue = false
}

extension EnvironmentValues {
    var devMarkSlot: DevMarkSlot {
        get { self[DevMarkSlotKey.self] }
        set { self[DevMarkSlotKey.self] = newValue }
    }

    var puzzleEndsAddress: Bool {
        get { self[PuzzleEndsAddressKey.self] }
        set { self[PuzzleEndsAddressKey.self] = newValue }
    }
}

/// One of the line's tools.
struct DevIconButton: View {
    let symbol: String
    let help: String
    var keys: String?
    var on = false
    let act: () -> Void
    @State private var hovering = false

    var body: some View {
        let shown = keys.flatMap { ShortcutStore.shared.display($0) }.map { "\(help) (\($0))" } ?? help
        Button(action: act) {
            Image(systemName: symbol)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(on || hovering ? LabColours.text : LabColours.muted)
                .frame(width: 24, height: 22)
                .background(RoundedRectangle(cornerRadius: Radius.control, style: .continuous)
                    .fill(on ? LabColours.agent.opacity(0.4) : hovering ? LabColours.fill : .clear))
                .contentShape(Rectangle())
        }
        .buttonStyle(Gives())
        .hovers($hovering)
        .help(shown)
        .accessibilityLabel(help)
    }
}
