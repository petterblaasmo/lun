import AppKit
import SwiftUI

/// The page area, one page or a split's: the AppKit stage that holds the
/// pages (see PaneStage.swift), and over each page what SwiftUI draws there —
/// its cover, its trouble, the field, the find bar — placed from where the
/// stage says the pages are.
struct SplitStage: View {
    @ObservedObject var browser: Browser
    /// The page or pair of the space on its way in (Browser.ahead): watched
    /// apart from the window, so the stage alone is drawn again for it.
    @ObservedObject var ahead: PageAhead
    /// Each page's corners, as a card (see CardEdge).
    var corner: CGFloat = 0
    /// The card's top square, under the row above it (CardClip.squareTop).
    var squareTop = false
    /// The rows above are in the page's colour (PaneStage.joined).
    var joined = false
    /// A bar lies along the pages' top (StageView.barsAbove).
    var barsAbove = false
    /// The page lent to WebKit's full screen window, as the window has it:
    /// told with the rest of the chrome, in the same pass (see
    /// ContentView.immersing), never on the stage's own.
    var immersed: Tab.ID? = nil
    /// Told as a page starts to lean under a swipe and once it is back
    /// (PaneStage.onLeans), for the ground the window has behind it.
    var leans: (Bool) -> Void = { _ in }
    @ObservedObject private var drag = TabDrag.shared
    /// Where each page on screen is, as the stage last said.
    @State private var frames: [Tab.ID: CGRect] = [:]
    /// The page under the pointer, with two up.
    @State private var hovered: Tab.ID?
    /// The pointer is on a page's controls (SplitControls.swift): they stay
    /// up even where the stage no longer says it is over that page.
    @State private var onControls: Tab.ID?

    /// What the stage shows: the page or pair of a space on its way in,
    /// already; otherwise the pair in front, or the tab in front.
    @MainActor
    static func shown(_ ahead: PageAhead.Shown?, in browser: Browser) -> (tabs: [Tab], split: TabSplit?, focused: Tab.ID?) {
        if let ahead { return (ahead.tabs, ahead.split, ahead.front.id) }
        let split = browser.activeSplit
        let tabs: [Tab] = split.map { pair in pair.tabs.compactMap { id in browser.tabs.first { $0.id == id } } }
            ?? browser.active.map { [$0] } ?? []
        return (tabs, split, browser.activeID)
    }

    /// Where a page's layers go. The stage tells a new page's frame a
    /// run-loop turn late (PaneStage.onFrames): with no frame for the page
    /// that just came, its ground and field weren't drawn, and a space
    /// landing on an empty tab showed the stage's flat grey for a frame
    /// (#1301). One page in the place of one page takes the frame it had;
    /// a pair waits for the stage.
    static func frame(for id: Tab.ID, in frames: [Tab.ID: CGRect], shown: Int) -> CGRect? {
        if let frame = frames[id] { return frame }
        guard shown == 1, frames.count == 1 else { return nil }
        return frames.first?.value
    }

    var body: some View {
        let stage = SplitStage.shown(ahead.shown, in: browser)
        let shown = stage.tabs, split = stage.split
        // Another space's pair isn't this window's to act on.
        let own = ahead.shown == nil
        // The stage alone says how big it is; what is drawn over each page
        // follows the frames it reports and has no say. Laid out beside the
        // stage, a page's frame from a moment ago held the stage at that
        // width: back from a video's full screen, the pages kept the whole
        // window's width, the stage reported it again, and the window's
        // content, too wide, was centred in it — the column cut off at the
        // left and the pages past the right edge, for good.
        PaneStageView(
            tabs: shown, split: split, focused: stage.focused,
            commit: { id, sizes in browser.setSplitSizes(id, sizes) },
            focus: { tab in browser.focusPane(tab) },
            frames: { frames = $0 },
            action: { action in
                switch action {
                case .swap: browser.swapSplit()
                case .rotate: browser.rotateSplit()
                case .even: browser.evenSplit()
                case .separate: if let tab = browser.active { browser.detachSplit(tab) }
                case .closeBoth: browser.closeSplit()
                case .scrollTogether: browser.toggleScrollTogether()
                }
            },
            hover: { hovered = $0 },
            // Over a peek, it is in the peek's own corner (PeekPanel).
            find: browser.finding && !browser.peekInFront ? browser : nil,
            accounts: browser.suggestionShown.map { (browser, $0) },
            pairing: browser.applePairing.map { (browser, $0) },
            corner: corner,
            joined: joined,
            barsAbove: barsAbove,
            immersed: immersed,
            leans: leans
        )
        .overlay(alignment: .topLeading) {
            ZStack(alignment: .topLeading) {
                ForEach(shown) { tab in
                    if let frame = SplitStage.frame(for: tab.id, in: frames, shown: shown.count) {
                        PaneLayers(browser: browser, tab: tab, paired: shown.count > 1, size: frame.size,
                                   hovered: hovered == tab.id, corner: corner,
                                   // One lying under another is round at its top.
                                   squareTop: squareTop && frame.minY < 1)
                            .frame(width: frame.width, height: frame.height)
                            .offset(x: frame.minX, y: frame.minY)
                            // At the pages' own frames, never on a spring:
                            // sprung down to nothing as a tab closed or the
                            // field came up, they overshot below zero, and
                            // AppKit got views of negative size on every
                            // frame before the loop that quit the app (#1097).
                            .transaction { $0.animation = nil }
                        // Developer Mode's line, in the room the stage
                        // left under the page (PaneStage.footed).
                        DevFoot(browser: browser, tab: tab, page: frame, corner: corner, inCard: squareTop)
                        // Where a coding agent acts on the page (AgentMarks).
                        AgentMarkLayer(tab: tab, page: frame)
                            .environment(\.spaceTint, browser.washSpace.tint)
                        // The page as it was before one changed it (BeforeAfter).
                        BeforeAfterLayer(tab: tab, page: frame, corner: corner)
                        // What you point at for one, and your notes (AgentNotes).
                        AgentNoteLayer(tab: tab, page: frame)
                            .environment(\.spaceTint, browser.washSpace.tint)
                        // What it asks before it submits there (AgentAsk).
                        AgentAskLayer(tab: tab, page: frame)
                            .environment(\.spaceTint, browser.washSpace.tint)
                    }
                }
                // The pages as they were, while a page comes or goes.
                PaneCurtainView()
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
                // Move, take out or close the page under the pointer, with
                // Settings › Browsing › Mouse and trackpad › Controls over a
                // page in Split View on. Not while a tab is carried over the
                // pages.
                if browser.prefs.splitControls, own, split != nil, shown.count > 1, drag.preview == nil {
                    ZStack(alignment: .topLeading) {
                        ForEach(Array(shown.enumerated()), id: \.element.id) { index, tab in
                            if let frame = frames[tab.id], hovered == tab.id || onControls == tab.id {
                                SplitPaneControls(browser: browser, tab: tab, index: index, count: shown.count)
                                    .onHover { on in onControls = on ? tab.id : (onControls == tab.id ? nil : onControls) }
                                    .frame(width: frame.width)
                                    .padding(.top, 8)
                                    .offset(x: frame.minX, y: frame.minY)
                                    .transition(.opacity)
                            }
                        }
                    }
                    .animation(Motion.quick, value: hovered)
                }
                // Over a page it could split, before the hand is at an edge
                // or has stopped: where letting go would split it. Gone once
                // the split itself is shown.
                if drag.preview == nil, let over = drag.over, over.browserID == ObjectIdentifier(browser),
                   let frame = frames[over.targetID] {
                    SplitDropHint(size: frame.size, edges: over.edges)
                        .frame(width: frame.width, height: frame.height)
                        .offset(x: frame.minX, y: frame.minY)
                        .transition(.opacity)
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                }
                if let preview = drag.preview, preview.browserID == ObjectIdentifier(browser) {
                    SplitDropPreview(preview: preview, tabs: browser.tabs,
                                     split: browser.tabs.first { $0.id == preview.targetID }.flatMap(browser.split(for:)))
                        .transition(.opacity)
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .animation(Motion.quick, value: drag.preview)
        .animation(Motion.quick, value: drag.over)
    }
}

/// The shape and the margin the bands and the preview's places share, so
/// nothing shifts as one gives way to the other.
private enum SplitDropSurface {
    static let inset: CGFloat = 6
    static var shape: RoundedRectangle { RoundedRectangle(cornerRadius: 10, style: .continuous) }
}

/// A page's edges while a tab is carried over it: the bands that split it,
/// as far in as TabDrag reads them, faint, so the page shows through. Over
/// the middle, letting go splits nothing; this says so before it happens.
private struct SplitDropHint: View {
    let size: CGSize
    /// The edges the tab may go to: the sides, the top and the foot, or both.
    let edges: Set<TabSplit.Edge>

    var body: some View {
        // The corners are the sides': the top and the foot have what is left.
        let sides = edges.contains(.left) ? min(size.width / 2, TabSplit.Edge.left.reach(in: size)) : 0
        ZStack {
            ForEach(TabSplit.Edge.allCases.filter(edges.contains), id: \.self) { edge in
                switch edge {
                case .left, .right:
                    band(edge).frame(width: sides).frame(maxWidth: .infinity, alignment: edge.before ? .leading : .trailing)
                case .top, .bottom:
                    band(edge).frame(height: edge.reach(in: size)).padding(.horizontal, sides)
                        .frame(maxHeight: .infinity, alignment: edge.before ? .top : .bottom)
                }
            }
        }
    }

    private func band(_ edge: TabSplit.Edge) -> some View {
        ZStack {
            SplitDropSurface.shape
                .fill(Palette.ground.opacity(0.35))
            SplitDropSurface.shape
                .strokeBorder(Palette.drop, lineWidth: 1)
            Image(systemName: edge.axis.symbol)
                .font(.system(size: 15))
                .foregroundStyle(Palette.muted)
        }
        .padding(SplitDropSurface.inset)
    }
}

/// What is drawn over one page of the stage. Nothing here takes a click
/// meant for the page: where it draws nothing, the page is under the pointer.
private struct PaneLayers: View {
    @ObservedObject var browser: Browser
    @ObservedObject var tab: Tab
    let paired: Bool
    let size: CGSize
    var hovered = false
    /// The page's corners, for Search's own pages drawn here (see InternalPages.swift).
    var corner: CGFloat = 0
    /// The card's top square (CardClip.squareTop), for the field's cover.
    var squareTop = false
    @Environment(\.displayScale) private var scale

    /// Lun's own drawing in the page's place, over the line the stage draws
    /// round the page (PaneStage.paint).
    private var covered: Bool {
        tab.page != nil || tab.isBlank || tab.floating || tab.failure != nil || (tab.elsewhere != nil && tab.asleep)
    }

    private var focused: Bool { browser.activeID == tab.id }

    /// Whose page the other one is, said on the page itself: under the
    /// pointer, or all the time while the tabs are folded away and nothing
    /// else on screen says so.
    @ViewBuilder
    private var whose: some View {
        if paired, !focused, hovered || browser.tabsAway, let host = tab.address?.host(), !tab.isBlank {
            Text(host.hasPrefix("www.") ? String(host.dropFirst(4)) : host)
                .font(.system(size: 12))
                .foregroundStyle(Palette.muted)
                .lineLimit(1)
                .padding(.horizontal, 10)
                .frame(height: 22)
                .background(Palette.ground, in: Capsule())
                .overlay(Capsule().strokeBorder(Palette.hairline, lineWidth: 1))
                .padding([.vertical, .leading], 10)
                // Beside the article's button in that corner, not over it.
                .padding(.trailing, tab.reader ? CGFloat(Reader.room) : 10)
                .allowsHitTesting(false)
                .transition(.opacity)
        }
    }

    var body: some View {
        ZStack {
            // The page's own layers — its cover, the floating video's line,
            // its trouble, the history disc — without the page, which is
            // the stage's.
            Page(tab: tab, holdsPage: false, corner: corner, browser: browser)
                // The same line where that one is covered, or only the bits
                // of it at the corners showed. At rest it is too faint to
                // be missed.
                .overlay {
                    if covered, corner > 0 {
                        Metrics.cardOutline(corner, squareTop: squareTop)
                            .strokeBorder(Palette.edgeMore, lineWidth: 1 / max(1, scale))
                            .allowsHitTesting(false)
                    }
                }

            if focused {
                if browser.fieldShowing {
                    CursorGround()
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .ignoresSafeArea()
                }
                // The window draws its own field on an empty tab: a second
                // field here could take the keys.
                if !browser.blankFieldOnWindow {
                    // Over a page with the field on the window, the window's.
                    if !(browser.fieldOnWindow && !tab.isBlank) {
                        Omnibox(browser: browser, over: !tab.isBlank, fitted: true, tab: tab.id,
                                corner: corner, squareTop: squareTop)
                    }
                }
            }

            // An empty page of a pair: the field, and the tabs already open,
            // to bring one in. Gone while something is typed, when the field's
            // own list is there.
            if paired, tab.isBlank {
                OpenTabsUntilTyped(typing: browser.typing, browser: browser, blank: tab)
            }

            // What this page asked, over this page alone.
            if let question = browser.paneQuestions.first(where: { $0.tab == tab.id }) {
                PaneQuestionCard(browser: browser, tab: tab, question: question, size: size)
                    .id(question.id)
                    // A card, so it comes as the other cards do.
                    .transition(.card)
            }
        }
        // As large as the page whatever is in it: with the keys in another
        // page nothing here filled it, and a tab let go on this one was
        // let go on nothing (SplitDropZone).
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        // Gone to another page: what the last one asked goes unanswered no
        // longer.
        .onChange(of: tab.committed) { _, _ in browser.dropPaneQuestions(for: tab.id) }
        .animation(Motion.settle, value: browser.paneQuestions.map(\.id))
        .overlay {
            // Over the page the link is on, focused or not.
            if browser.prefs.showsLinks {
                // Beside the downloads tab at the window's edge, not under
                // it (DownloadFlight.swift).
                let room = browser.downloadsEdge ? DownloadFlight.edgeRoom : 0
                let right = browser.sidebar && browser.prefs.sidePosition == .right
                LinkBubble(status: browser.linkStatus, page: paired ? tab.built : nil,
                           leadingRoom: right ? 0 : room, trailingRoom: right ? room : 0)
            }
        }
        // The accounts under a sign-in box are the stage's (PaneStage.showAccounts):
        // drawn here, they were under the page. So is Apple Passwords' code card
        // (PaneStage.showPairing).
        .overlay(alignment: .topTrailing) { whose }
        .animation(Motion.quick, value: hovered)
        .background { SplitDropZone(browser: browser, tab: tab, kind: .stage) }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(tab.label.isEmpty ? "New Tab" : tab.label)
        .accessibilityHint(paired && !focused ? "Click to focus this page" : "")
        .accessibilityAction(named: "Focus page") {
            if paired { browser.focusPane(tab) }
        }
        .clipped()
    }
}

private struct SplitDropPreview: View {
    let preview: TabDrag.Preview
    let tabs: [Tab]
    /// The split the page under the hand is in, which the carried tab
    /// joins: its pages are shown with the carried one among them.
    var split: TabSplit? = nil

    private var carried: String {
        let label = tabs.first { $0.id == preview.sourceID }?.label ?? ""
        return label.isEmpty ? "New Tab" : label
    }

    /// Each page as it would stand, the carried one marked: of a page
    /// alone, the two halves there always were.
    private var places: [(id: String, title: String, proposed: Bool)] {
        let label: (Tab.ID) -> String = { id in tabs.first { $0.id == id }?.label ?? "Page" }
        var row = (split?.tabs ?? [preview.targetID]).filter { $0 != preview.sourceID }
            .map { (id: $0.uuidString, title: label($0), proposed: false) }
        let at = row.firstIndex { $0.id == preview.targetID.uuidString }.map { preview.side.before ? $0 : $0 + 1 } ?? row.count
        row.insert((id: "carried", title: carried, proposed: true), at: min(at, row.count))
        return row
    }

    var body: some View {
        let lying = preview.side.axis == .horizontal ? AnyLayout(HStackLayout(spacing: PaneStage.gutter))
            : AnyLayout(VStackLayout(spacing: PaneStage.gutter))
        lying {
            ForEach(places, id: \.id) { place in
                half(title: place.title, proposed: place.proposed)
            }
        }
        // Once round the whole, not round each place: between two, the gap
        // is the one the split will have.
        .padding(SplitDropSurface.inset)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Palette.ground.opacity(0.12))
    }

    private func half(title: String, proposed: Bool) -> some View {
        ZStack {
            SplitDropSurface.shape.fill(proposed ? Palette.placeFill : Palette.ground.opacity(0.42))
            SplitDropSurface.shape
                .strokeBorder(proposed ? Palette.place : Palette.placeRest, lineWidth: 1)
            Text(title.isEmpty ? "New Tab" : title)
                .font(.system(size: 13, weight: proposed ? .medium : .regular))
                .foregroundStyle(proposed ? Palette.placeName : Palette.placeNameRest)
                .lineLimit(1)
                .padding(.horizontal, 20)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// The tabs already open, on an empty page of a pair, until something is
/// typed: watching the field itself, so the pane isn't drawn again per key.
private struct OpenTabsUntilTyped: View {
    @ObservedObject var typing: FieldState
    let browser: Browser
    let blank: Tab

    var body: some View {
        if typing.typed.isEmpty {
            OpenTabs(browser: browser, blank: blank)
                .transition(.opacity)
        }
    }
}

/// The open tabs an empty page of a pair can take, most recently used
/// first. A click brings one in; the empty page goes.
private struct OpenTabs: View {
    @ObservedObject var browser: Browser
    let blank: Tab

    private var candidates: [Tab] {
        let pair = browser.split(for: blank)
        return browser.tabs
            .filter { tab in
                tab.id != blank.id && pair?.contains(tab.id) != true && !tab.bench
                    && !tab.isBlank && tab.shy == blank.shy
            }
            .sorted { $0.touched > $1.touched }
            .prefix(6)
            .map { $0 }
    }

    var body: some View {
        let list = candidates
        GeometryReader { geo in
            if !list.isEmpty {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Or bring in an open tab")
                        .font(.system(size: 12))
                        .foregroundStyle(Palette.muted)
                        .padding(.horizontal, 10)
                        .padding(.bottom, 4)
                    ForEach(list) { tab in
                        OpenTabRow(tab: tab) { browser.fill(blank, with: tab) }
                    }
                }
                // As wide as the field, its rows' text under the field's.
                .padding(.horizontal, 12)
                .frame(width: Omnibox.width(in: geo.size), alignment: .leading)
                .frame(maxWidth: .infinity)
                // Under the field (Omnibox.under).
                .offset(y: Omnibox.under(in: geo.size) + 15)
            }
        }
    }
}

private struct OpenTabRow: View {
    @ObservedObject var tab: Tab
    let bring: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: bring) {
            HStack(spacing: 8) {
                Mark(icon: tab.icon, letter: tab.monogram, size: 15)
                    .frame(width: 15, height: 15)
                Text(tab.label.isEmpty ? "New Tab" : tab.label)
                    .font(.system(size: 12.5))
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .foregroundStyle(hovering ? Palette.ink : Palette.soft)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 10)
            .frame(height: 28)
            .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(hovering ? Palette.hover : .clear))
            .contentShape(Rectangle())
        }
        // A button, where a tap on a stack was all it had: the keyboard
        // can press it, and it gives.
        .buttonStyle(Gives(to: 0.98))
        .hovers($hovering)
        .accessibilityLabel(tab.label)
        .accessibilityHint("Bring this tab into the split")
    }
}

/// alert(), confirm() or prompt() from a page of the pair, over that page
/// only: the page dims, the other one goes on working. Named for the site
/// that asks — the asking frame's own — and plain, so nothing on it passes
/// for Search's. It takes no keys by itself: typing meant for the other page
/// stays there, and a prompt's field gets the keys when it is clicked, which
/// also focuses the page. For its first half second it takes no click, so
/// one already on its way can't land on OK.
private struct PaneQuestionCard: View {
    @ObservedObject var browser: Browser
    let tab: Tab
    let question: PaneQuestion
    let size: CGSize

    @State private var text = ""
    @State private var ready = false

    private var prompting: Bool { if case .prompt = question.kind { return true } else { return false } }
    /// How far down the page it hangs: less on a low one.
    private var top: CGFloat { size.height < 400 ? 12 : 56 }

    var body: some View {
        ZStack(alignment: .top) {
            // The page under it, out of reach until it is answered.
            Rectangle()
                .fill(Palette.ground.opacity(0.62))
                .contentShape(Rectangle())
                .onTapGesture { browser.focusPane(tab) }
            VStack(alignment: .leading, spacing: 10) {
                Text(question.host.isEmpty ? "This page says" : question.host)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Palette.ink)
                    .lineLimit(1)
                    .truncationMode(.middle)
                ScrollView {
                    Text(question.message)
                        .font(.system(size: 13))
                        .foregroundStyle(Palette.ink)
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                // On a low page, one above another, what is asked scrolls
                // so its answers stay on the page.
                .frame(maxHeight: min(200, max(18, size.height - top - (prompting ? 150 : 118))))
                .fixedSize(horizontal: false, vertical: true)
                if prompting {
                    TextField("", text: $text)
                        .textFieldStyle(.roundedBorder)
                        .font(.system(size: 13))
                        .onSubmit { if ready { answer(true) } }
                }
                HStack(spacing: 8) {
                    Spacer(minLength: 0)
                    // The pills every other question has. Dimmed for the
                    // half second a page's question can't be answered by
                    // a click meant for the page.
                    if question.kind != .alert {
                        Pill("Cancel", large: true) { answer(false) }.disabled(!ready)
                    }
                    Pill("OK", filled: true, large: true) { answer(true) }.disabled(!ready)
                }
                .padding(.top, 2)
            }
            .padding(18)
            .frame(width: min(380, max(0, size.width - 32)))
            .elevated(.float, in: RoundedRectangle(cornerRadius: Radius.panel, style: .continuous))
            .simultaneousGesture(TapGesture().onEnded { browser.focusPane(tab) })
            .padding(.top, top)
        }
        .onAppear {
            if case .prompt(let given) = question.kind { text = given }
            let wait = max(0, 0.5 - Date().timeIntervalSince(question.asked))
            DispatchQueue.main.asyncAfter(deadline: .now() + wait) { ready = true }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("\(question.host.isEmpty ? "This page" : question.host) asks")
    }

    private func answer(_ ok: Bool) {
        browser.answer(question, ok: ok, text: prompting ? text : nil)
    }

}
