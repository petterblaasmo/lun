import AppKit
import SwiftUI

// The line under a page whose site is in Developer Mode (DevMode.swift), or
// that a coding agent works in (AgentYourLine). It has no ground of its own:
// it stands on the window's, in the space's colour, as the column beside the
// page does, and the page stays a card with four round corners over it. The
// agent, or else the site's address; the console's errors and the failed
// requests since the page last loaded (as its dev tab's recorder has them,
// DevTabRecorder, for a site on this Mac), in colour only while there are
// any; what the page is tried on (DevEmulation); and the inspector ⌥⌘I
// opens, a reload that skips the cache, and × to turn Developer Mode off
// for the site.
//
// It takes a line of the window rather than floating over the page: the
// stage makes the page that much shorter (PaneStage), so nothing of the
// page is under it.

/// The line in the room the stage left under a page (PaneStage.footed), and
/// the panel between the two while it is open (DevPanel).
struct DevFoot: View {
    /// What the stage takes from a page for it: the line, one for Developer
    /// Mode and an agent both, and the panel while that is open.
    @MainActor
    static func room(_ tab: Tab) -> CGFloat {
        guard footed(tab) else { return 0 }
        let mode = DevMode.shared
        return DevStatusLine.height + (mode.isOn(tab) && mode.panel(for: tab) != nil ? DevPanel.height : 0)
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
    /// The page and its foot are inside one card, under the rows above the
    /// page (CardClip.squareTop), not on the window's frame.
    var inCard = false
    @ObservedObject private var mode = DevMode.shared
    /// For Settings' switch for local sites.
    @ObservedObject private var prefs = Shared.prefs
    @ObservedObject private var agents = AgentControl.shared
    @Environment(\.displayScale) private var scale

    /// On the window's frame, under a page that is a card of its own.
    private var framed: Bool { corner > 0 && !inCard }

    var body: some View {
        let dev = mode.isOn(tab)
        let agent = agents.lineSession(for: tab)
        // As the stage decides it: a page of the web on screen here, tall
        // enough to spare the line.
        if dev || agent != nil, tab.isWeb, !tab.asleep, !tab.floating, page.height > DevStatusLine.height * 3 {
            VStack(spacing: 0) {
                if dev, let kind = mode.panel(for: tab) { panel(kind) }
                DevStatusLine(browser: browser, tab: tab, viewport: page.size, agent: agent, dev: dev)
                    .frame(height: DevStatusLine.height)
                    // Further in, clear of the window's own round corners.
                    .padding(.horizontal, corner == 0 ? 6 : 0)
                    // In line with the column's foot beside it, and near the
                    // middle of the frame seen under the page.
                    .offset(y: framed ? 2 : 0)
            }
            // Edge to edge it is over the stage's own ground, and washed as
            // the rows above the page are (Toolbar), a hairline between it
            // and a page that has no edge of its own.
            .background { if corner == 0 { SpaceWash(browser) } }
            .overlay(alignment: .top) { if corner == 0 { Palette.hairline.frame(height: 1) } }
            .environment(\.greys, framed ? .frame : .white)
            .environment(\.spaceTint, browser.washSpace.tint)
            .frame(width: page.width)
            .offset(x: page.minX, y: page.maxY)
            .transition(.opacity)
        }
    }

    /// A card under the page's, as another page beside it is; edge to edge,
    /// or inside the page's card, a part of it over a hairline.
    @ViewBuilder
    private func panel(_ kind: DevPanel.Kind) -> some View {
        let view = DevPanelView(tab: tab, kind: kind)
        if framed {
            let shape = RoundedRectangle(cornerRadius: corner, style: .continuous)
            view
                .background(Palette.ground)
                .clipShape(shape)
                .overlay(shape.strokeBorder(Color.primary.opacity(CardEdge.edge), lineWidth: 1 / max(scale, 1)).allowsHitTesting(false))
                .padding(.top, Metrics.cardGap)
                .frame(height: DevPanel.height)
        } else {
            view
                .background(Palette.ground)
                .frame(height: DevPanel.height)
                .overlay(alignment: .bottom) { Palette.hairline.frame(height: 1) }
        }
    }
}

/// What rises from the window's foot (ContentView.bars), clear of the line
/// under the page in front.
struct OverFoot: ViewModifier {
    @ObservedObject var browser: Browser
    @ObservedObject private var mode = DevMode.shared
    @ObservedObject private var agents = AgentControl.shared

    func body(content: Content) -> some View {
        let room = browser.active.map(DevFoot.footed) == true && AgentLab.shared.shownIn != ObjectIdentifier(browser)
        content.padding(.bottom, room ? DevStatusLine.height : 0)
    }
}

/// The line itself: who or what is here at its start, the page's state and
/// the tools at its end, as quiet as the column's own until pointed at.
struct DevStatusLine: View {
    static let height: CGFloat = 32

    let browser: Browser
    @ObservedObject var tab: Tab
    let viewport: CGSize
    /// The agent that works in the tab, in the address's place.
    var agent: AgentSession?
    /// The site is in Developer Mode; otherwise the line is the agent's alone.
    var dev = true
    /// The counts to draw at once, for a picture of the line.
    var shown: LabTally?
    @ObservedObject private var mode = DevMode.shared
    /// For the hammer's name, which a package installed or removed changes.
    @ObservedObject private var packages = DevToolsPackages.shared
    @ObservedObject private var asks = AgentAsk.shared
    @ObservedObject private var marks = AgentMarks.shared
    @Environment(\.greys) private var greys
    @State private var tally: LabTally?
    @State private var width: CGFloat = 0

    /// A step held here while the window's card asks about another page's:
    /// the line has the question, and all its room.
    private var answers: Bool {
        asks.question(for: tab) != nil && !marks.holds(tab.id) && asks.pending(in: browser)?.0 !== tab
    }

    var body: some View {
        HStack(spacing: 12) {
            if let agent {
                AgentYourLine(tab: tab, session: agent, answers: answers)
                    .layoutPriority(-1)
            } else if width >= 640 {
                address.layoutPriority(-1)
            }
            if !(agent != nil && answers) {
                Spacer(minLength: 0)
                if dev {
                    HStack(spacing: 2) {
                        counts
                        if width >= (agent == nil ? 560 : 680) { DevEmulationMenus(tab: tab, viewport: viewport) }
                        greys.hairlineOnTile.frame(width: 1, height: 12).padding(.horizontal, 4)
                        tools
                    }
                    .fixedSize()
                }
            }
        }
        .font(.system(size: 12).monospacedDigit())
        .foregroundStyle(greys.muted)
        .lineLimit(1)
        .padding(.leading, agent == nil ? 10 : 6)
        .padding(.trailing, 6)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
        .task(id: tab.id) { await count() }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(dev ? "Developer Mode" : "Coding agent")
    }

    /// The server in ink and the rest quiet, as the address field says it,
    /// selectable to copy a part of it: the whole of what the field cuts.
    @ViewBuilder private var address: some View {
        if let url = tab.pageAddress {
            HStack(spacing: 7) {
                DevMark()
                Self.said(url, ink: greys.soft)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .textSelection(.enabled)
            }
        }
    }

    static func said(_ url: URL, ink: Color) -> Text {
        let whole = url.absoluteString
        guard let host = url.host() else { return Text(whole) }
        let server = url.port.map { "\(host):\($0)" } ?? host
        guard let at = whole.range(of: server) else { return Text(whole) }
        let rest = String(whole[at.upperBound...])
        return Text(server).foregroundStyle(ink) + Text(rest == "/" ? "" : rest)
    }

    /// Each opens the panel at its own (DevPanel).
    @ViewBuilder private var counts: some View {
        if let tally = shown ?? tally {
            count(.console, tally.errors == 0 ? "No errors" : tally.errors == 1 ? "1 error" : "\(tally.errors) errors",
                  bad: tally.errors > 0)
            count(.network, tally.failed == 0 ? (tally.total == 1 ? "1 request" : "\(tally.total) requests")
                                              : "\(tally.failed) of \(tally.total) failed",
                  bad: tally.failed > 0)
        }
    }

    /// A count that opens the panel at `kind`, or closes it there.
    private func count(_ kind: DevPanel.Kind, _ words: String, bad: Bool) -> some View {
        let open = mode.panel(for: tab) == kind
        return Button { mode.show(open ? nil : kind, for: tab) } label: {
            Text(verbatim: words).fontWeight(bad ? .medium : .regular)
        }
        .buttonStyle(FootChip(on: open, tint: bad ? greys.warning : nil))
        .help(open ? "Close the panel" : "Show \(kind.title)")
        .accessibilityAddTraits(open ? .isSelected : [])
    }

    private var tools: some View {
        let url = tab.pageAddress
        return HStack(spacing: 2) {
            BeforeAfterChip(tab: tab)
            if AgentNotes.can(tab) {
                AgentNoteChip(tab: tab)
            }
            tool("hammer", packages.inspectorTitle, keys: "view.inspector") { browser.toggleInspector() }
            tool("arrow.clockwise", "Reload Ignoring Cache", keys: "view.reloadOrigin") { tab.reload(fromOrigin: true) }
            tool("xmark", "Turn Off Developer Mode for This Site", keys: "view.developerMode") {
                mode.set(false, for: url, shy: tab.shy)
            }
        }
    }

    /// One of the line's tools, as the window's other small buttons are.
    private func tool(_ symbol: String, _ help: String, keys: String? = nil, _ act: @escaping () -> Void) -> some View {
        IconButton(symbol, label: help, glyph: 11, size: 22, hit: 24, tint: greys.muted, wash: greys.wash, tip: "", action: act)
            .shortcutHelp(help, keys)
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

/// A word or a symbol in the line, or in the bar over an agent's page
/// (AgentWatchBar): bare at rest, on a wash under the pointer, and in the
/// space's colour while what it stands for is on.
struct FootChip: ButtonStyle {
    var on = false
    /// At rest, where it isn't the ground's quiet grey.
    var tint: Color?

    func makeBody(configuration: Configuration) -> some View {
        Chip(configuration: configuration, on: on, tint: tint)
    }

    private struct Chip: View {
        let configuration: Configuration
        let on: Bool
        let tint: Color?
        @Environment(\.greys) private var greys
        @Environment(\.spaceTint) private var space
        @State private var hovering = false

        var body: some View {
            configuration.label
                .font(.system(size: 12).monospacedDigit())
                .foregroundStyle(tint ?? (on || hovering ? greys.ink : greys.muted))
                .lineLimit(1)
                .padding(.horizontal, 7)
                .frame(height: 22)
                .background(RoundedRectangle(cornerRadius: Radius.control, style: .continuous)
                    .fill(on ? greys.accent(space).opacity(0.16) : hovering || configuration.isPressed ? greys.wash : .clear))
                .contentShape(Rectangle())
                .modifier(Give(pressed: configuration.isPressed, to: 0.96))
                .hovers($hovering)
        }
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
