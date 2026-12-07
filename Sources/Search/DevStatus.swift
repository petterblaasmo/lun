import AppKit
import SwiftUI

// Developer Mode's status line (DevMode.swift), under a page whose site is
// in it, in the Agent Lab's look: drawn dark in either appearance, as the
// Lab's own line is. The site, the page's size and scale, the console's
// errors and the failed requests since the page last loaded — as its dev
// tab's recorder has them (DevTabRecorder), for a site on this Mac — and
// the tools the floating bar had: Web Inspector, a reload that skips the
// cache, the cache kept off for the site's reloads, and × to turn
// Developer Mode off for the site.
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
    /// over it while that is open (DevPanel); and a coding agent's line
    /// and its steps, while one works in the tab (AgentLine), or the line
    /// offering its tabs closed once it is done (AgentDone).
    @MainActor
    static func room(_ tab: Tab) -> CGFloat {
        let mode = DevMode.shared
        let dev = mode.isOn(tab) ? DevStatusLine.height + (mode.panel(for: tab) != nil ? DevPanel.height : 0) : 0
        return dev + AgentLines.room(tab) + AgentDone.room(tab)
    }

    /// Whether a tab's page has a foot at all: its site in Developer Mode,
    /// an agent working in it, or one done with it.
    @MainActor
    static func footed(_ tab: Tab) -> Bool {
        DevMode.shared.isOn(tab) || AgentControl.shared.lined.contains(tab.id) || AgentDone.shared.offer(for: tab) != nil
    }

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
    @ObservedObject private var lines = AgentLines.shared
    @ObservedObject private var done = AgentDone.shared

    var body: some View {
        let dev = mode.isOn(tab)
        let agent = agents.lineSession(for: tab)
        let offer = agent == nil ? done.offer(for: tab) : nil
        // As the stage decides it: a page of the web on screen here, tall
        // enough to spare the line.
        if dev || agent != nil || offer != nil, tab.isWeb, !tab.asleep, !tab.floating, page.height > DevStatusLine.height * 3 {
            VStack(spacing: 0) {
                PageFoot(corner: corner)
                    .fill(LabColours.raised, style: FillStyle(eoFill: true))
                    .frame(height: corner)
                    .clipped()
                    .allowsHitTesting(false)
                VStack(spacing: 0) {
                    if let agent {
                        if lines.panel(for: tab) {
                            AgentStepsPanel(tab: tab, session: agent)
                                .frame(height: DevPanel.height)
                        }
                        AgentLine(tab: tab, session: agent)
                            .frame(height: AgentLine.height)
                    }
                    if let offer {
                        if offer.summaryOpen {
                            AgentSummaryPanel(offer: offer)
                                .frame(height: DevPanel.height)
                        }
                        AgentDoneLine(offer: offer)
                            .frame(height: AgentLine.height)
                    }
                    if dev {
                        if let kind = mode.panel(for: tab) {
                            DevPanelView(tab: tab, kind: kind)
                                .frame(height: DevPanel.height)
                        }
                        DevStatusLine(browser: browser, tab: tab, viewport: page.size, corner: corner)
                            .frame(height: DevStatusLine.height)
                    }
                }
                .clipShape(UnevenRoundedRectangle(bottomLeadingRadius: corner, bottomTrailingRadius: corner,
                                                  style: .continuous))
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

/// What the line counts, for a page with a recorder.
struct DevStatusLine: View {
    static let height: CGFloat = 28

    let browser: Browser
    @ObservedObject var tab: Tab
    let viewport: CGSize
    let corner: CGFloat
    @ObservedObject private var mode = DevMode.shared
    @State private var tally: LabTally?
    @State private var width: CGFloat = 0

    var body: some View {
        HStack(spacing: 14) {
            HStack(spacing: 8) {
                DevChip(dark: true)
                if width >= 860, let url = tab.pageAddress {
                    // The whole address, selectable to copy a part of it.
                    Text(url.absoluteString)
                        .font(.system(size: 11.5, design: .monospaced))
                        .foregroundStyle(LabColours.text)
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
                let shown = mode.emulation(for: tab).size.map {
                    CGSize(width: min($0.width, viewport.width), height: min($0.height, viewport.height))
                } ?? viewport
                item("Viewport", Text(verbatim: "\(Int(shown.width))×\(Int(shown.height))"))
                item("Scale", Text(verbatim: "\(Int((tab.zoom * 100).rounded()))%"))
            }
            if let tally {
                // Each opens the panel at its own (DevPanel).
                opens(.console) {
                    item("Console", Text(verbatim: tally.errors == 1 ? "1 error" : "\(tally.errors) errors")
                        .foregroundColor(Color(nsColor: tally.errors == 0 ? Palette.NS.safe : Palette.NS.unsafe)))
                }
                opens(.network) {
                    HStack(spacing: 4) {
                        Text("Network")
                        Text(verbatim: "\(tally.failed) failed")
                            .foregroundColor(tally.failed == 0 ? LabColours.text : Color(nsColor: Palette.NS.unsafe))
                            .fontWeight(.medium)
                        Text(verbatim: "of \(tally.total)")
                    }
                    .fixedSize()
                }
            }
            Spacer(minLength: 0)
            if width >= 480 { DevEmulationMenus(tab: tab) }
            tools
        }
        .font(.system(size: 12).monospacedDigit())
        .foregroundStyle(LabColours.muted)
        .lineLimit(1)
        .padding(.leading, 10 + corner / 3)
        .padding(.trailing, 6 + corner / 3)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(LabColours.raised)
        .overlay(alignment: .top) { LabColours.line.frame(height: 1) }
        .environment(\.colorScheme, .dark)
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
        .task(id: tab.id) { await count() }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Developer Mode")
    }

    private var tools: some View {
        let url = tab.pageAddress
        let noCache = mode.skipsCache(url)
        return HStack(spacing: 2) {
            DevIconButton(symbol: "hammer", help: "Web Inspector", keys: "view.inspector") { browser.toggleWebInspector() }
            DevIconButton(symbol: "arrow.clockwise", help: "Reload Ignoring Cache", keys: "view.reloadOrigin") {
                tab.reload(fromOrigin: true)
            }
            DevIconButton(symbol: noCache ? "externaldrive.fill.badge.xmark" : "externaldrive.badge.xmark",
                    help: noCache ? "Cache Off for This Site's Reloads — Turn On" : "Turn Cache Off for This Site's Reloads",
                    on: noCache) {
                mode.setSkipsCache(!noCache, for: url)
            }
            DevIconButton(symbol: "xmark", help: "Turn Off Developer Mode for This Site", keys: "view.developerMode") {
                mode.set(false, for: url, shy: tab.shy)
            }
        }
        .fixedSize()
    }

    /// A count that opens the panel at `kind`, or closes it there.
    private func opens(_ kind: DevPanel.Kind, _ label: () -> some View) -> some View {
        let open = mode.panel(for: tab) == kind
        return Button { mode.show(open ? nil : kind, for: tab) } label: {
            label()
                .padding(.horizontal, 6)
                .padding(.vertical, 2)
                .background(RoundedRectangle(cornerRadius: Radius.control, style: .continuous)
                    .fill(open ? LabColours.fill : .clear))
                .contentShape(Rectangle())
        }
        .buttonStyle(Gives())
        .padding(.horizontal, -6)
        .help(open ? "Close the panel" : "Show \(kind.title)")
    }

    private func item(_ name: String, _ value: Text) -> some View {
        HStack(spacing: 4) {
            Text(name)
            value.foregroundColor(LabColours.text).fontWeight(.medium)
        }
        .fixedSize()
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
    var body: some View {
        Image(systemName: "chevron.left.forwardslash.chevron.right")
            .font(.system(size: 11, weight: .medium))
            .foregroundStyle(Palette.muted)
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
