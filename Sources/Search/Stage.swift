import SwiftUI
import WebKit

/// Everything below the strip: the page, the line that says it is coming, and
/// the sentence that says it never did.
///
/// The tab is watched from here rather than from the window. A tab is a class,
/// so going from blank to loaded changes nothing about the value the window
/// hands down — SwiftUI sees the same reference, re-runs nothing, and the page
/// arrives in WebKit without ever being put on screen. Watching it here is
/// what turns that into a redraw. Nor are the settings watched here: every
/// page doing it drew itself again at each change of any setting, the
/// column's width dragged through included.
struct Page: View {
    @ObservedObject var tab: Tab
    /// False where the page itself is held elsewhere (see PaneStage.swift)
    /// and only what goes over it is wanted here.
    var holdsPage = true
    /// The page's corners, as a card on the window's frame (see CardEdge).
    var corner: CGFloat = 0
    /// The window, for a tab showing one of Search's own pages, which are
    /// drawn here in the web page's place (see InternalPages.swift).
    var browser: Browser?
    /// The page leans under a swipe (StageView.lean).
    var leans = true

    var body: some View {
        ZStack {
            // A blank tab owns no page to paint over this, and a tab that
            // gets one is no longer blank, so the ground goes with the load.
            // Split panes draw their layers through here too.
            // Cut to the card's corners itself, as Search's own pages are:
            // the card's clip doesn't reach under the page's AppKit view.
            if tab.isBlank {
                PageGround(browser: browser)
                    .clipShape(RoundedRectangle(cornerRadius: corner, style: .continuous))
            }
            // A tab put down with ⌘W has no view, and asking for one here
            // would build an empty one a frame before the stage moves on.
            //
            // Nor is a floating page asked for. Handing the same view over
            // before and after the float changes nothing SwiftUI can see, so
            // the stage was never told to take it back when it landed, and
            // the tab stayed empty. Nothing, then the page, is a change.
            if holdsPage {
                WebStage(page: !tab.isWeb || tab.asleep || tab.floating || tab.closed ? nil : tab.web, corner: corner, leans: leans)
            }

            if let page = tab.page, let browser {
                InternalPageView(browser: browser, tab: tab, page: page, corner: corner)
            }

            if let cover = tab.cover {
                // The page as it was left, while it is rebuilt underneath —
                // anchored where the page itself starts, and never in the
                // way of a click meant for the page. Up at once, since what
                // it covers is not fit to be seen (a page waking up, or one
                // landing from the floating window); off with a fade.
                Image(nsImage: cover)
                    .resizable()
                    .aspectRatio(contentMode: .fill)
                    // No smaller than nothing: a picture taken in a window of
                    // another shape would otherwise ask for its own size, and
                    // push the column aside until the page woke (#664).
                    .frame(minWidth: 0, maxWidth: .infinity, minHeight: 0, maxHeight: .infinity,
                           alignment: .topLeading)
                    .clipped()
                    .allowsHitTesting(false)
                    .transition(.asymmetric(insertion: .identity, removal: .opacity))
            }

            if tab.showingPDF, tab.isWeb, !tab.asleep, !tab.floating, tab.failure == nil {
                // The PDF's pages and contents, from its corner.
                PDFColumn(tab: tab)
                    .id(tab.id)
                    .transition(.opacity)
            }

            if tab.reader, Shared.prefs.readerFollowsLook {
                // One for each tab: the look it shows is the one the tab's
                // article wears.
                ReaderLook(tab: tab)
                    .id(tab.id)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
                    .transition(.opacity)
            }

            if tab.floating {
                // The tab is not empty, its page is simply elsewhere. Saying so
                // is kinder than a white rectangle.
                Text("This page is playing in the floating window.")
                    .font(.system(size: 13))
                    .foregroundStyle(Palette.muted)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(Palette.ground)
                    .transition(.opacity)
            }

            if let elsewhere = tab.elsewhere, tab.asleep, let browser {
                // Its page is on screen in another window: one page for each
                // tab, not a copy loading here (PageHandover.swift).
                ElsewhereCard(picture: elsewhere.picture, corner: corner) { browser.showHere(tab) }
                    .transition(.opacity)
            }

            if let failure = tab.failure {
                Trouble(message: failure, tab: tab, browser: browser, signIn: tab.wifiSignIn) { tab.reload() }
                    .clipShape(RoundedRectangle(cornerRadius: corner, style: .continuous))
                    .transition(.opacity)
            }

            Swiping(pulling: tab.pulling)
        }
        .animation(Motion.quick, value: tab.page?.kind)
        .animation(Motion.quick, value: tab.failure)
        .animation(Motion.quick, value: tab.wifiSignIn)
        .animation(Motion.quick, value: tab.floating)
        .animation(Motion.quick, value: tab.elsewhere == nil)
        .animation(Motion.quick, value: tab.reader)
        .animation(Motion.quick, value: tab.showingPDF)
        .animation(Motion.dissolve, value: tab.cover == nil)
    }
}

/// A tab whose page is on screen in another window (PageHandover.swift): the
/// page as that window last showed it, faded under the ground, and a card
/// saying where it is. A click anywhere on it, or Show Here, brings it.
struct ElsewhereCard: View {
    var picture: NSImage?
    var corner: CGFloat = 0
    let showHere: () -> Void

    var body: some View {
        ZStack {
            Palette.ground
            if let picture {
                // No smaller than nothing, as the waking cover: a picture
                // from a window of another shape mustn't size the stage.
                Image(nsImage: picture)
                    .resizable()
                    .aspectRatio(contentMode: .fill)
                    .frame(minWidth: 0, maxWidth: .infinity, minHeight: 0, maxHeight: .infinity, alignment: .topLeading)
                    .clipped()
                    .opacity(0.28)
                    .accessibilityHidden(true)
            }
            VStack(spacing: 14) {
                Image(systemName: "macwindow.on.rectangle")
                    .font(.system(size: 20))
                    .foregroundStyle(Palette.muted)
                    .accessibilityHidden(true)
                VStack(spacing: 6) {
                    Text("Open in another window")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(Palette.ink)
                    Text("Each tab is one page, in the window that shows it.")
                        .font(.system(size: 13))
                        .foregroundStyle(Palette.muted)
                }
                .multilineTextAlignment(.center)
                Pill("Show Here", filled: true, large: true, action: showHere)
            }
            .padding(.horizontal, 28)
            .padding(.vertical, 24)
            .elevated(.float, in: RoundedRectangle(cornerRadius: Radius.panel, style: .continuous), fill: Palette.raised)
            .padding(24)
        }
        .contentShape(Rectangle())
        .onTapGesture(perform: showHere)
        .clipShape(RoundedRectangle(cornerRadius: corner, style: .continuous))
        .accessibilityElement(children: .contain)
    }
}

/// What a sideways swipe puts over the page: the disc, or the list a held
/// one opens. The page's own stage, and a small window's (Little.swift).
struct Swiping: View {
    @ObservedObject var pulling: Pulling

    var body: some View {
        let pull = pulling.pull
        ZStack {
            if let pull, pull.stops != nil {
                // In the disc's place, grown from its own edge: it sits in a
                // frame as wide as the window, and grown from that frame's
                // middle it would slide in from the middle.
                HistoryList(pull: pull)
                    .id(pull.back)
                    .transition(.swiped(from: pull.back ? .leading : .trailing))
            } else if let pull {
                Disc(pull: pull)
                    // A disc for each edge, never one that changes edges: a
                    // view whose alignment flips is a view that glides the
                    // whole way across the window to get there.
                    .id(pull.back)
                    // A short fade and a little growth, both ways. Anything
                    // longer is still arriving when a quick flick has already
                    // let go. From its own edge, as the list above: grown
                    // from the middle of a frame as wide as the window, it
                    // faded in well inside the page and slid to the edge.
                    // Let go and the page's own after all, it only fades,
                    // where it stands: the hand had moved nothing back.
                    .transition(pull.released ? .opacity : .pop(from: pull.back ? .leading : .trailing))
            }
        }
        .animation(Motion.dissolve, value: pull == nil)
    }
}

/// The disc a sideways swipe brings in from the edge.
///
/// White, with a hairline, like everything else that floats over a page. A
/// line of ink winds round it as the fingers go and closes at the point where
/// letting go would mean it. Turn back and it unwinds. Let go while it is
/// closed and it turns to ink, pressed in a little, for as long as the page
/// takes to answer; then it leaves with the page.
///
/// It follows the fingers directly, with no spring between: a spring reads
/// as lag on a quick flick, and a quick flick is how most people swipe.
private struct Disc: View {
    let pull: Pull

    var body: some View {
        // The fingers can travel as far as they like; the disc stops short.
        let reach = 150 * (1 - exp(-pull.travel / 110))
        let answered = pull.released || pull.going

        Face(pull: pull, closed: pull.armed ? 1 : 0)
            // Closing and opening the ring alone; how far it is wound, and
            // the disc's place, are the fingers' (see Face).
            .animation(Motion.quick, value: pull.armed)
            // ⌘ held: the page opens in a new tab, and this one stays (#722).
            .overlay(alignment: .topTrailing) {
                if pull.newTab {
                    NewTabMark()
                        .offset(x: 2, y: -2)
                        .transition(.scale.combined(with: .opacity))
                }
            }
            .animation(Motion.quick, value: pull.newTab)
            .scaleEffect(pull.going ? 1.08 : pull.released ? 0.94 : 1)
            .animation(Motion.quick, value: answered)
            .opacity(pull.going ? 0 : 1)
            // Whole from the first point, a little way in from the edge, drawn
            // further in as the fingers go — and a step further on its way out
            // with the page.
            .offset(x: (pull.back ? 1 : -1) * (10 + reach * 0.2 + (pull.going ? 12 : 0)))
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: pull.back ? .leading : .trailing)
            .allowsHitTesting(false)
            .animation(Motion.dissolve, value: pull.going)
    }

    /// The disc itself: its ground, the ring and the arrow. `closed`, 0 to
    /// 1, is how far the last of the ring has come round since the swipe
    /// was armed, and the only part of the winding that is ever on its way:
    /// run together with the rest, the ring trailed the fingers for as long
    /// as it took to close.
    private struct Face: View, Animatable {
        let pull: Pull
        var closed: CGFloat

        var animatableData: CGFloat {
            get { closed }
            set { closed = newValue }
        }

        var body: some View {
            let grown = pull.wound + (1 - pull.wound) * closed
            let answered = pull.released || pull.going
            ZStack {
                // Let go: ink over the ground, whose edge and shadow stay.
                Circle()
                    .fill(Palette.ink)
                    .opacity(answered ? 1 : 0)
                    .animation(Motion.quick, value: answered)
                // How far there is to go, wound round the edge, closed when it
                // is armed.
                Circle()
                    .trim(from: 0, to: grown)
                    .stroke(Palette.ink, style: StrokeStyle(lineWidth: 1.5, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                    .padding(0.75)
                // Back from a small window's first page closes it, and says so.
                Image(systemName: pull.leaves ? "xmark" : pull.back ? "arrow.left" : "arrow.right")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(answered ? Palette.ground : Palette.ink.opacity(0.4 + 0.6 * grown))
                    .animation(Motion.quick, value: answered)
            }
            .frame(width: 52, height: 52)
            .elevated(.float, in: Circle())
            .scaleEffect(0.86 + 0.14 * grown)
            // The fingers', at once.
            .transaction { $0.animation = nil }
        }
    }
}

/// A small + on the swipe's disc: letting go opens a new tab.
private struct NewTabMark: View {
    var body: some View {
        Image(systemName: "plus")
            .font(.system(size: 9, weight: .bold))
            .foregroundStyle(Palette.ground)
            .frame(width: 18, height: 18)
            .background(Palette.ink, in: Circle())
            .overlay(Circle().strokeBorder(Palette.ground, lineWidth: 1.5))
    }
}

/// A swipe held once armed: the pages that way, in place of the disc, at
/// the same edge. The one letting go would open is lit, and stays where the
/// disc was while the list slides under it with the fingers (see
/// PageView.climb). Let go, that row turns to ink, as the disc does, and
/// the list fades where it is.
private struct HistoryList: View {
    let pull: Pull

    /// A row and the gap under it.
    private static let pitch: CGFloat = 30

    var body: some View {
        let reach = 150 * (1 - exp(-pull.travel / 110))
        let count = pull.stops?.count ?? 0
        let answered = pull.released || pull.going
        // The lit row's middle on the disc's line, the list around it.
        let slide = -(CGFloat(pull.picked) - CGFloat(count - 1) / 2) * HistoryList.pitch
        VStack(spacing: 2) {
            ForEach(Array((pull.stops ?? []).enumerated()), id: \.offset) { index, stop in
                HStack(spacing: 8) {
                    icon(stop.url)
                        .frame(width: 14, height: 14)
                    Text(stop.title.isEmpty ? (stop.url.host() ?? stop.url.absoluteString) : stop.title)
                        .font(.system(size: 12.5))
                        .foregroundStyle(index != pull.picked ? Palette.soft : answered ? Palette.ground : Palette.ink)
                        .lineLimit(1)
                        .truncationMode(.tail)
                    Spacer(minLength: 0)
                    if pull.newTab, index == pull.picked {
                        Image(systemName: "plus")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(answered ? Palette.ground : Palette.soft)
                    }
                }
                .padding(.horizontal, 9)
                .frame(height: 28)
                .background(
                    // The card's corner less the gap to it (16 − 5).
                    RoundedRectangle(cornerRadius: Radius.card, style: .continuous)
                        .fill(answered ? Palette.ink : Palette.picked)
                        .opacity(index == pull.picked ? 1 : 0)
                )
            }
        }
        .padding(5)
        .frame(width: 240)
        .elevated(.float, in: RoundedRectangle(cornerRadius: Radius.panel, style: .continuous))
        .scaleEffect(pull.going ? 0.96 : 1)
        .opacity(pull.going ? 0 : 1)
        .offset(x: (pull.back ? 1 : -1) * (10 + reach * 0.2), y: slide)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: pull.back ? .leading : .trailing)
        .allowsHitTesting(false)
        .animation(Motion.settle, value: pull.picked)
        .animation(Motion.quick, value: answered)
        .animation(Motion.dissolve, value: pull.going)
    }

    @ViewBuilder
    private func icon(_ url: URL) -> some View {
        if let image = Favicons.shared.cached(for: url) {
            Image(nsImage: image).resizable().interpolation(.high)
        } else {
            Image(systemName: "globe")
                .font(.system(size: 11))
                .foregroundStyle(Palette.muted)
        }
    }
}

/// The one place a page is allowed to be. Tabs hand their web view over when
/// they become the live one and get it back untouched when they don't — no
/// reload, no lost scroll position, no forgotten form.
struct WebStage: NSViewRepresentable {
    let page: NSView?
    var corner: CGFloat = 0
    /// The stage has a ground of its own (StageView.grounded).
    var grounded = false
    var leans = true

    // The hosted page's previous bounds are not an ideal size for this layout.
    // Accept the offered room so a window can shrink around its browser chrome.
    func sizeThatFits(_ proposal: ProposedViewSize, nsView: StageView, context: Context) -> CGSize? {
        guard let width = proposal.width, let height = proposal.height,
              width.isFinite, height.isFinite else { return nil }
        return CGSize(width: width, height: height)
    }

    func makeNSView(context: Context) -> StageView { StageView() }

    func updateNSView(_ view: StageView, context: Context) {
        view.corner = corner
        view.tint = context.environment.spaceTint
        view.grounded = grounded
        view.steady = !leans
        view.show(page)
    }
}

/// A page going with the column as ⌘S slides it (PaneStage.Ride): its stage
/// is the card's size at every frame, and this is where that is heading.
///
/// WebKit is given the stage's size only once it has drawn the one before,
/// so it is never more than one size behind: every frame or two for most
/// pages, whose text and layout then follow the column's edge. Given all of
/// them, heavy pages (YouTube, GitHub, Apple's documentation) fell 10 to 20
/// frames behind and took the column's frames with them. One that keeps
/// taking longer than `slow` over a size is given no more on the way: going
/// wider, the last one at once, and going narrower, as the column lands. It
/// is carried along at the size it has meanwhile, so it moves all the same.
struct PageRide {
    /// The page's size when the slide is over.
    var goal: CGSize
    /// How much of the slide is left, from 1 to 0.
    var left: CGFloat
    /// The page's leading edge is the one that moves: the column is there.
    var leading: Bool
    /// How much of what is left the card goes in a second, at its pace now.
    var pace: CGFloat = 0
    /// Laid out at `goal` at once: the folded column out for a look and back
    /// where the page makes room for it (Browser.peek). Given each size on
    /// the way, as ⌘S's slide does, a page was laid out again some 25 times
    /// a slide, and a heavy one (GitHub, YouTube) fell behind the column and
    /// kept reflowing after it had landed. Once, WebKit lays it out as the
    /// column starts, and what it drew is stretched to the card on the way
    /// (`layout`), the drawing at the old size fading over it (PageGhost).
    var whole = false

    /// Twice over this, or once over `stuck`, and the page is a slow one.
    static let slow: CFTimeInterval = 0.045
    static let stuck: CFTimeInterval = 0.09
    /// What most pages take over a size: two frames and a half at 120 Hz.
    static let usual: CFTimeInterval = 0.02
    static let frame: CFTimeInterval = 1.0 / 120
    /// How far ahead a growing page is asked for, at least: a size is seen
    /// until the next is drawn, so it has to last for that one too. Asked
    /// only as far ahead as one takes, a page was up to 60 points short at
    /// the far edge as the column went, a header's end off with it.
    static let lead: CFTimeInterval = 0.035
    /// How far the page's drawing may trail the moving edge, at the start:
    /// three frames' worth, and less for a page that isn't keeping up.
    static let trail: CGFloat = 150
    static let slowTrail: CGFloat = 48
    /// A drawing narrower than its stage leaves the page's own colour
    /// beside it: no more than this beside the column, where it read as a
    /// gap opening between the column and the page (seen on screen,
    /// 11 Dec 2026). The rest is at the far edge.
    static let bare: CGFloat = 6
    /// The column has as good as landed: ten points to go.
    static let landing: CGFloat = 0.04

    /// Where a drawing `drawn` wide goes in a stage `width` wide: against
    /// the edge that stays, where a header's links would be seen to shake if
    /// it were not, as long as it is only a frame or two late. Any later and
    /// the rest of it goes with the edge that moves, until at the end it is
    /// against that edge altogether. `behind`, 0 to 1, is how sure it is
    /// that the page isn't keeping up, and lets go of the first edge sooner.
    ///
    /// A page that keeps up as it grows is ahead of its stage: what it is
    /// too wide stays under the column, and its far end where it belongs.
    func shift(drawn: CGFloat, width: CGFloat, behind: CGFloat) -> CGFloat {
        guard leading else { return 0 }
        // Stretched to the card (`layout`), from its leading edge.
        if whole { return 0 }
        let late = width - drawn
        if late < 0, goal.width >= width, behind < 1 { return late }
        let trail = (Self.trail + (Self.slowTrail - Self.trail) * behind) * left
        return min(min(trail, Self.bare), max(-trail, late))
    }

    /// How wide the page's layout is taken to be with the card `width` wide,
    /// on the way between two sizes it has been laid out at once each: every
    /// drawing of it is stretched across to that, so what is at the page's
    /// edges and in its middle goes with the card's own edges. Put in its new
    /// place at once instead, a page's middle went 128 points in one frame,
    /// and its near side stood still while the column came over it. A page
    /// wider than its window is as wide at both, and only goes along.
    static func layout(at width: CGFloat, from: (width: CGFloat, layout: CGFloat), to: (width: CGFloat, layout: CGFloat)) -> CGFloat {
        guard abs(to.width - from.width) >= 1 else { return to.layout }
        return from.layout + (to.layout - from.layout) * (width - from.width) / (to.width - from.width)
    }

    /// How much of what is `left` of ⌘S's spring (Motion.docking, damped all
    /// the way) goes in the next `time` seconds. From the card's pace alone,
    /// nothing as it starts and rising after, the first sizes were short.
    static func gone(of left: CGFloat, in time: CFTimeInterval) -> CGFloat {
        guard left > 0.001, left <= 1 else { return 0 }
        func rest(_ x: Double) -> Double { (1 + x) * exp(-x) }
        var low = 0.0, high = 12.0
        for _ in 0..<24 {
            let middle = (low + high) / 2
            if rest(middle) > Double(left) { low = middle } else { high = middle }
        }
        return 1 - CGFloat(rest(low + time * 2 * .pi / Motion.dockResponse)) / left
    }

    /// The size to lay the page out at now, given the one it last was asked
    /// for, whether WebKit has drawn that, and whether it is a slow page.
    func size(asked: CGSize, drawn: Bool, slow: Bool, stage: CGSize, took: CFTimeInterval = 0) -> CGSize {
        if left <= 0 || whole { return goal }
        if slow { return goal.width > asked.width || left < Self.landing ? goal : asked }
        guard drawn else { return asked }
        // Growing, a little ahead, so the page is there when the card is:
        // a size behind, a bare strip ran along the column's edge. What is
        // too wide is cut, which is how it is left going narrower.
        guard goal.width > stage.width else { return stage }
        let soon = max(Self.lead, took * 1.5 + Self.frame)
        let ahead = min(1, max(pace * CGFloat(soon), Self.gone(of: left, in: soon)))
        // Never back: the card slowing down, what is ahead of it now is
        // short of what was asked for a moment ago.
        // In whole points, as every other size of the page is: between
        // them, its viewport is a fraction of a CSS pixel wide.
        return CGSize(width: min(goal.width, max(asked.width, (stage.width + (goal.width - stage.width) * ahead).rounded(.up))),
                      height: min(goal.height, (stage.height + (goal.height - stage.height) * ahead).rounded(.up)))
    }
}

/// What WebKit last drew of a page, kept against the edge of the page that
/// moved least since, until WebKit has drawn it at its new size.
///
/// ⌘S lays the page out again at every frame of the column's slide (see
/// ContentView's stage), so that what is against the page's edges, a
/// header's logo and links, goes with them, as what is in its middle does.
/// WebKit draws each new size a frame or two late, and until then shows
/// what it drew at the size before from the page's top left corner: the
/// page's far edge, which stays where it is, was a frame or two behind the
/// card's, a header's links going to and fro by as much as the card had
/// moved meanwhile, cut by WebKit's own view where the page had shrunk.
/// Kept against the edge that stayed, the drawing is where it belongs on
/// that side, and what moves with the column is a frame behind, which
/// moving it doesn't show. What it leaves bare is in the colour WebKit
/// gives the page's surround, as Browser.cover does.
///
/// Laid out once instead, at the new size, and carried in the card's
/// middle, what was against the page's edges was off the card while the
/// column slid and snapped into place as it stopped (fold_settle.py).
@MainActor
final class PinnedDrawing {
    /// How far across the page is put from its place.
    private(set) var shift: CGFloat = 0
    /// Lay the page out here again: WebKit has drawn something new.
    var moved: () -> Void = {}
    /// Where the page was in its window when WebKit last had it drawn at
    /// its size, for which edge has moved least since.
    private var rest: CGRect?
    /// A page whose drawing stays at a size other than its own, after a
    /// second of nothing changing: left as it is.
    private var givenUp: (size: CGSize, drawn: CGSize)?
    private var since = CACurrentMediaTime()
    private var last: (size: CGSize, drawn: CGSize)?
    private var watch: CFRunLoopObserver?
    private var watched: [(layer: CALayer, seen: NSKeyValueObservation)] = []
    /// Between WebKit's changes to its layers (`look`), in whatever order:
    /// one of them is still from before.
    private var midCommit = false
    /// WebKit's own clip, round the view, lifted while the drawing is wider
    /// than the view and kept against its trailing edge: the stage cuts it.
    private weak var unclipped: CALayer?
    private(set) var clipsStage = false
    /// The bare side and foot, in the page's surround.
    private(set) var covers: [FoldCover] = []
    /// The page as it was drawn before the slide (PageRide.whole). The
    /// stage's alone to keep: once faded, what it was drawn on goes with it.
    private(set) weak var ghost: PageGhost?
    /// To be made as the page is first placed, before it is asked for more.
    private var wantsGhost = false
    /// When the slide was turned back: a drawing at the size it goes to can
    /// then be from before, with another at the other size still to come.
    private var turned: CFTimeInterval?
    /// How wide the page was laid out at the widths it goes between, as far
    /// as WebKit has drawn them: the drawing's own, or more for a page wider
    /// than its window.
    private var layouts: [(width: CGFloat, layout: CGFloat)] = []
    private var ends: (from: CGFloat, to: CGFloat)?

    /// When the size WebKit is now drawing was asked for, while ⌘S's slide
    /// takes the page along.
    private var asked: CFTimeInterval?
    /// How many sizes in a row took longer than PageRide.slow.
    private var lates = 0
    /// How long WebKit took over the last size it was asked for.
    private var took: CFTimeInterval = 0
    /// The page isn't keeping up with this slide. Found out afresh each
    /// time the page narrows, and kept for the next time it grows and no
    /// longer: there a slow page has the rest of its room bare until it is
    /// drawn, and one size on the way first had it wait twice as long. Kept
    /// for good, one busy moment had a page carried along ever after, its
    /// one long step slower to draw than the short ones.
    private var slow = false
    private var growing = false
    private var slowNarrowing = false

    /// `fresh`: from rest, not turned back on the way.
    func startRide(growing: Bool, whole: Bool = false, fresh: Bool = true) {
        if fresh || !whole {
            layouts = []
            ends = nil
        }
        if !whole {
            dropGhost()
        } else if let ghost, ghost.superview != nil {
            // Turned back on the way: this is the page it goes back to, or
            // it covers the page until that is drawn.
            ghost.fade(out: false)
            turned = CACurrentMediaTime()
        } else {
            wantsGhost = true
            turned = nil
        }
        if !self.growing { slowNarrowing = slow }
        self.growing = growing
        asked = nil
        lates = 0
        took = 0
        slow = growing && slowNarrowing
    }

    func dropGhost() {
        ghost?.removeFromSuperview()
        ghost = nil
        wantsGhost = false
        turned = nil
    }

    /// Another page in this stage: what is known of the last one, and
    /// WebKit's clip lifted round it, are not this one's.
    func newPage() {
        slow = false
        slowNarrowing = false
        startRide(growing: false)
        letGo(rest: nil)
        givenUp = nil
    }

    /// Where `web` goes in `stage`, and the size it is laid out at, as ⌘S's
    /// slide takes it along; nil once the slide is over and WebKit has
    /// drawn the page at its size, or where there is nothing to go by.
    /// `landed`: when the slide was over, nil while it goes.
    func place(_ web: WKWebView, in stage: NSView, riding ride: PageRide,
               landed: CFTimeInterval?) -> (shift: CGFloat, size: CGSize, stretch: CGFloat)? {
        guard let window = stage.window, !window.inLiveResize, let root = web.layer, let clip = Self.frameClip(web) else {
            asked = nil
            return nil
        }
        let seen = ride.whole ? Self.drawing(clip) : clip
        let drawn = root.convert(seen.bounds, from: seen).size
        guard drawn.width > 0, drawn.height > 0 else { asked = nil; return nil }
        let bounds = stage.bounds.size
        func near(_ a: CGSize, _ b: CGSize) -> Bool { abs(a.width - b.width) < 1 && abs(a.height - b.height) < 1 }
        let now = CACurrentMediaTime()
        let stretch = ride.whole ? haunt(web, in: stage, clip: clip, drawn: drawn, goal: ride.goal, landed: landed != nil, now: now) : 1
        let done = near(drawn, web.frame.size)
        if let asked {
            let late = now - asked > PageRide.slow
            if done {
                took = now - asked
                lates = late ? lates + 1 : 0
                self.asked = nil
            }
            if lates > 1 || now - asked > PageRide.stuck { slow = true }
        } else if !done {
            // Not drawn yet as the slide took it up, a tab just chosen:
            // timed from here, or it would be waited for and never be slow.
            asked = now
        }
        if let landed {
            if near(drawn, bounds) {
                asked = nil
                // Scroll bars that take room leave WebKit's clip short of the
                // page for good: in its place all the same, not waited for.
                if ride.whole, seen !== clip { givenUp = (bounds, root.convert(clip.bounds, from: clip).size) }
                return nil
            }
            // Given up on a second after the slide, whatever was asked of it
            // when: a page whose drawing never takes its view's size was
            // asked for nothing new, and was watched for good. Left in its
            // place, not kept against an edge from before the slide, which
            // sent it across by the column's width for a second more.
            if now - landed > 1 {
                asked = nil
                rest = stage.convert(stage.bounds, to: nil)
                givenUp = (bounds, drawn)
                ghost?.fade(out: true)
                return nil
            }
        }
        let size = landed != nil ? bounds : ride.size(asked: web.frame.size, drawn: done, slow: slow, stage: bounds, took: took)
        if !near(size, web.frame.size) { asked = now }
        // From two frames and a half late to three more.
        let behind = slow ? 1 : asked.map { min(1, max(0, (now - $0 - PageRide.usual) / 0.025)) } ?? 0
        let scale = window.backingScaleFactor
        shift = (ride.shift(drawn: drawn.width, width: bounds.width, behind: behind) * scale).rounded() / scale
        // The drawing may reach past the view either way: the stage cuts it.
        if unclipped == nil, let outer = web.layer?.sublayers?.first(where: \.masksToBounds) {
            outer.masksToBounds = false
            unclipped = outer
        }
        clipsStage = true
        // In the drawing's own terms, which the stage stretches.
        cover(stage, web: web, drawn: drawn, width: bounds.width / stretch)
        look(clip, whole: ride.whole)
        return (shift, size, stretch)
    }

    /// How much the page's drawing is stretched across, its old one put over
    /// it and stretched to the same, until WebKit has drawn the size it goes
    /// to and that reaches the card's far edge.
    private func haunt(_ web: WKWebView, in stage: NSView, clip: CALayer, drawn: CGSize, goal: CGSize,
                       landed: Bool, now: CFTimeInterval) -> CGFloat {
        let laid = max(drawn.width, Self.contentWidth(clip) ?? 0)
        func same(_ a: CGFloat, _ b: CGFloat) -> Bool { abs(a - b) < 1 }
        // Known once WebKit's whole commit is in: taken between its two
        // changes, a page's new width went down for its old size, and it was
        // taken for one that is as wide at both.
        if !midCommit {
            layouts.removeAll { same($0.width, drawn.width) }
            layouts.append((drawn.width, laid))
        }
        if ends.map({ !same($0.from, goal.width) && !same($0.to, goal.width) }) ?? true { ends = (drawn.width, goal.width) }
        let there = same(drawn.width, goal.width) && abs(drawn.height - goal.height) < 1
        if wantsGhost {
            wantsGhost = false
            if !there, let made = web.layer.flatMap({ PageGhost.make(of: $0, drawn: drawn, laid: laid) }) {
                stage.addSubview(made)
                ghost = made
            }
        }
        // Not drawn at that width yet: as wide as it, or as it is now where
        // that is wider still.
        func end(_ width: CGFloat) -> (width: CGFloat, layout: CGFloat) {
            if midCommit, same(width, drawn.width), same(width, goal.width) { return (width, laid) }
            return layouts.first { same($0.width, width) } ?? (width, laid > max(width, drawn.width) + 1 ? laid : width)
        }
        let width = stage.bounds.width
        var stretch: CGFloat = 1
        if let ends, laid > 1 { stretch = PageRide.layout(at: width, from: end(ends.from), to: end(ends.to)) / laid }
        // In its place, exactly itself: nothing left soft by a hair.
        if stretch <= 0 || abs(stretch - 1) * drawn.width < 0.25 { stretch = 1 }
        if let ghost, ghost.superview === stage {
            ghost.lie(over: stage, stretch: laid / ghost.laid, width: width / stretch)
            if there, landed || drawn.width * stretch >= width - 1, turned.map({ now - $0 > PageRide.stuck }) ?? true {
                ghost.fade(out: true)
            }
        }
        return stretch
    }

    /// All of the page as WebKit last drew it, scroll bars that take room
    /// and all, which its `clip` leaves out: with a mouse, a page was never
    /// taken for drawn at its size.
    static func drawing(_ clip: CALayer) -> CALayer {
        clip.superlayer?.sublayers?.first { $0.name == "overhang areas" && $0.bounds.width >= clip.bounds.width } ?? clip
    }

    /// How wide the page in WebKit's `clip` is laid out, whatever its window.
    static func contentWidth(_ clip: CALayer) -> CGFloat? { contentRoot(clip)?.bounds.width }

    private static func contentRoot(_ clip: CALayer) -> CALayer? {
        func find(_ layer: CALayer, _ depth: Int) -> CALayer? {
            if layer.name == "content root" { return layer }
            guard depth < 3 else { return nil }
            for sub in layer.sublayers ?? [] { if let found = find(sub, depth + 1) { return found } }
            return nil
        }
        return find(clip, 0)
    }

    /// The layer WebKit clips `web`'s main frame to, which takes the view's
    /// size in the same commit as WebKit's drawing at it.
    static func frameClip(_ web: WKWebView) -> CALayer? {
        func find(_ layer: CALayer, _ depth: Int) -> CALayer? {
            if layer.name == "frame clipping" { return layer }
            guard depth < 5 else { return nil }
            for sub in layer.sublayers ?? [] { if let found = find(sub, depth + 1) { return found } }
            return nil
        }
        return web.layer.flatMap { find($0, 0) }
    }

    /// The shift for `web` in `stage` as it is laid out now.
    func place(_ web: WKWebView?, in stage: NSView) -> CGFloat {
        // Still fading after the slide, unless the window has another size.
        if let ghost, !ghost.goingAway || abs(ghost.over - stage.bounds.width) >= 1 { dropGhost() }
        // Where the column fades, as with its slide: the page grows under
        // it, and what isn't drawn yet is to be where the column still
        // stands, not bare at the far side (Browser.moveColumn).
        guard let web, let window = stage.window, !window.inLiveResize, !Motion.reduced || Motion.fadesColumn,
              let root = web.layer, let clip = Self.frameClip(web) else { return letGo(rest: nil) }
        // Where WebKit last drew the page, in the web view's own terms.
        let drawn = root.convert(clip.bounds, from: clip).size
        guard drawn.width > 0, drawn.height > 0 else { return letGo(rest: nil) }
        let size = stage.bounds.size
        let place = stage.convert(stage.bounds, to: nil)
        func near(_ a: CGSize, _ b: CGSize) -> Bool { abs(a.width - b.width) < 1 && abs(a.height - b.height) < 1 }
        if near(drawn, size) { givenUp = nil; return letGo(rest: place) }
        if let givenUp, near(givenUp.size, size), near(givenUp.drawn, drawn) { return letGo(rest: nil) }
        if last.map({ !near($0.size, size) || !near($0.drawn, drawn) }) ?? true {
            last = (size, drawn)
            since = CACurrentMediaTime()
        } else if CACurrentMediaTime() - since > 1 {
            givenUp = (size, drawn)
            return letGo(rest: nil)
        }
        guard let rest else { return letGo(rest: nil) }
        let trailing = abs(place.maxX - rest.maxX) < abs(place.minX - rest.minX)
        let scale = window.backingScaleFactor
        shift = trailing ? ((size.width - drawn.width) * scale).rounded() / scale : 0
        // Wider than the view and kept against its trailing edge, it runs
        // past the view's leading one, which WebKit's own layer cuts.
        let lift = shift < 0
        if lift, unclipped == nil, let clip = web.layer?.sublayers?.first(where: \.masksToBounds) {
            clip.masksToBounds = false
            unclipped = clip
        } else if !lift {
            unclip(false)
        }
        clipsStage = lift
        cover(stage, web: web, drawn: drawn, width: size.width)
        look(clip)
        return shift
    }

    /// The parts of the stage the drawing leaves bare.
    private func cover(_ stage: NSView, web: WKWebView, drawn: CGSize, width: CGFloat) {
        var bounds = stage.bounds
        bounds.size.width = width
        let top = stage.isFlipped ? bounds.minY : bounds.maxY
        let span = CGRect(x: bounds.minX + shift, y: stage.isFlipped ? top : top - drawn.height,
                          width: drawn.width, height: drawn.height)
        var bare: [CGRect] = []
        if span.minX > bounds.minX + 0.25 {
            bare.append(CGRect(x: bounds.minX, y: bounds.minY, width: span.minX - bounds.minX, height: bounds.height))
        }
        if span.maxX < bounds.maxX - 0.25 {
            bare.append(CGRect(x: span.maxX, y: bounds.minY, width: bounds.maxX - span.maxX, height: bounds.height))
        }
        if drawn.height < bounds.height - 0.25 {
            let foot = bounds.height - drawn.height
            bare.append(CGRect(x: bounds.minX, y: stage.isFlipped ? bounds.maxY - foot : bounds.minY, width: bounds.width, height: foot))
        }
        while covers.count > bare.count { covers.removeLast().removeFromSuperview() }
        while covers.count < bare.count {
            let cover = FoldCover()
            cover.wantsLayer = true
            covers.append(cover)
        }
        let colour = web.underPageBackgroundColor.cgColor
        for (cover, rect) in zip(covers, bare) {
            // Over the page, where nothing of its drawing is: the web
            // view's own ground there is black or white with the theme.
            // Under the old drawing, which is over all of it.
            if let ghost, ghost.superview === stage {
                if cover.superview !== stage { stage.addSubview(cover, positioned: .below, relativeTo: ghost) }
            } else if cover.superview !== stage || stage.subviews.last !== cover {
                stage.addSubview(cover, positioned: .above, relativeTo: nil)
            }
            if cover.frame != rect { cover.frame = rect }
            cover.layer?.backgroundColor = colour
        }
    }

    /// Looked at again as WebKit sizes its clip, and at the end of each
    /// turn of the main run loop, while the page is out of its place: so
    /// that the page goes to its place in the same frame as WebKit's new
    /// drawing. WebKit's commit of its layers, between two turns, can be
    /// sent on to the screen before the turn ends, and the page was a frame
    /// late now and then, a header's far end half a column off.
    ///
    /// `whole`: the page's own layer and its whole drawing too, which WebKit
    /// gives their new sizes before its clip's or after, in the same commit.
    /// Placed by one of them alone, the page was stretched for the layout it
    /// had before, 256 points off.
    private func look(_ clip: CALayer, whole: Bool = false) {
        let layers = whole ? [clip, Self.contentRoot(clip), Self.drawing(clip)].compactMap { $0 } : [clip]
        if watched.count != layers.count || zip(watched, layers).contains(where: { $0.layer !== $1 }) {
            stopWatching()
            watched = layers.map { layer in
                (layer, layer.observe(\.bounds) { [weak self] _, _ in
                    MainActor.assumeIsolated { self?.committing() }
                })
            }
        }
        guard watch == nil else { return }
        watch = CFRunLoopObserverCreateWithHandler(nil, CFRunLoopActivity.beforeWaiting.rawValue, true, 1_900_000) { [weak self] _, _ in
            MainActor.assumeIsolated { self?.moved() }
        }
        if let watch { CFRunLoopAddObserver(CFRunLoopGetMain(), watch, .commonModes) }
    }

    /// Let go of from within its own call too: kept until that is over.
    private func stopWatching() {
        guard !watched.isEmpty else { return }
        let old = watched
        watched = []
        old.forEach { $0.seen.invalidate() }
        DispatchQueue.main.async { withExtendedLifetime(old) {} }
    }

    private func committing() {
        midCommit = true
        moved()
        midCommit = false
    }

    private func unclip(_ keep: Bool) {
        guard !keep, let clip = unclipped else { return }
        clip.masksToBounds = true
        unclipped = nil
    }

    /// Drawn at its size, or nothing to keep: the page in its place.
    @discardableResult
    func letGo(rest place: CGRect?) -> CGFloat {
        if let place { rest = place }
        last = nil
        shift = 0
        clipsStage = false
        unclip(false)
        covers.forEach { $0.removeFromSuperview() }
        covers.removeAll()
        stopWatching()
        if let watch {
            CFRunLoopRemoveObserver(CFRunLoopGetMain(), watch, .commonModes)
            self.watch = nil
        }
        return 0
    }
}

final class StageView: NSView {
    /// What this stage has been told to show, and the only thing it keeps.
    ///
    /// It used to track that *and* what it was holding, and reconcile the two.
    /// One divergence between them — a page taken by the floating window, a tab
    /// closed at the wrong moment, an update that arrived out of order — and
    /// the stage would sit there holding nothing while believing it held
    /// something. That is the white page, and it came back every time from a
    /// different direction because the bookkeeping had many ways to slip.
    ///
    /// Now there is one fact and one rule: show `wanted`, and put that right on
    /// every layout. Nothing to fall out of step with.
    private weak var wanted: NSView?

    /// A page on its way out to the floating window (Browser.lift), kept
    /// here unseen under the one on show until the little window takes it,
    /// or it turns out to have nothing playing. Taken out of every window
    /// as the tab changed, the page let go of the layers it had drawn and
    /// built them all again in the little window, its video last; going out
    /// by switching tabs still jumped where ⇧⌘P didn't. Kept in a window,
    /// it goes out the way ⇧⌘P sends it.
    private weak var parting: NSView?

    /// A page on its way back from full screen, once chosen (see `bringHome`).
    private var homecoming: NSKeyValueObservation?

    /// The page whose video was full screen, its placeholder here, when
    /// another tab was shown in front of it (idea 936). Chosen again while
    /// still full screen, it has only that placeholder here, which WebKit
    /// draws white: the stage was a white screen, the video gone from it.
    private weak var leftFullScreen: WKWebView?

    /// A page WebKit has brought home from full screen while another tab is
    /// on show (Preferences.keepsWindow, or ⌃Tab from the video). It lands
    /// here under its placeholder, which WebKit takes away only once the
    /// page has painted again. Taken out of the window at once, it never
    /// painted, the placeholder stayed for good, and every blank tab showed
    /// that picture under its wall until Search was quit. So it is kept,
    /// unseen, until the placeholder goes, or for a moment at most.
    private weak var landing: WKWebView?
    /// The page lent to full screen from here while another tab was shown:
    /// the only one WebKit brings home behind it.
    private weak var awayFromHere: WKWebView?
    private var landingSince: Date?
    private static let landingLimit: TimeInterval = 2

    /// How a page is asked to end its full screen: as its own button does.
    /// Its own property for the tests, which can't go full screen.
    var endFullScreen: (WKWebView) -> Void = { web in
        web.evaluateInSearch("if (document.fullscreenElement) document.exitFullscreen(); void 0")
    }

    /// How the window gets its column back from a page that fills the screen
    /// (see Tab.immersed). The tests' too.
    var chromeBack: (WKWebView) -> Void = { web in
        Browsers.all.lazy.flatMap(\.tabs).first { $0.built === web }?.immersed = false
    }

    /// Told as the page shown here is taken out by another hand, its tab
    /// closed or put down, while it is still in the window and drawn
    /// (PaneStage.keepClosing).
    var losing: ((NSView) -> Void)?

    /// Cut to its own edges while the stage slides it to its place
    /// (PaneStage.slide), round or square.
    var slides = false {
        didSet {
            guard slides != oldValue else { return }
            layer?.masksToBounds = slides || corner > 0
            needsLayout = true
        }
    }

    /// Pages on a call — camera, microphone or screen in use — kept here
    /// unseen under the one on show when you go to another tab, as long as
    /// the call lasts. Taken out of the window, a page is one WebKit counts
    /// as out of sight: its timers held to once a second, its animation
    /// frames stopped. A call site that hands the camera on from a loop of
    /// its own (Google Meet takes about 45 pictures a second from it, by
    /// ImageCapture) stalls with it, and on a Meet call the others saw your
    /// picture frozen until you came back to the tab, where Safari and
    /// Chrome keep sending. Kept in the window, the page carries on as it
    /// did in front. Only pages on a call: any other tab still leaves the
    /// window, and is slowed and put to sleep as before.
    private var calls: [ObjectIdentifier: CallWatch] = [:]

    /// Whether this page is using the camera, the microphone or the screen.
    /// Muted counts: a camera turned off from the call's own button is a
    /// call still going.
    static func onCall(_ view: NSView) -> Bool {
        guard let web = view as? WKWebView else { return false }
        if web.cameraCaptureState != .none || web.microphoneCaptureState != .none { return true }
        if #available(macOS 15.4, *) { return ExtensionCapture.screen(web) }
        return false
    }

    /// Whether this page is one kept here unseen for its call.
    func holdsCall(_ view: NSView) -> Bool {
        calls[ObjectIdentifier(view)]?.web === view
    }

    /// A call's page back here unseen, its little window closed while another
    /// tab is in front: in no window, it would stall as one taken out does
    /// (`calls`), and closing the window is no hanging up.
    func takeBack(_ page: WKWebView) {
        guard window != nil, page !== wanted, page.superview == nil, Self.onCall(page) else { return }
        page.alphaValue = 0
        addSubview(page, positioned: .below, relativeTo: nil)
        page.frame = bounds
        hold(page)
    }

    func keep(_ page: NSView) {
        guard page.superview === self else { return }
        parting = page
    }

    func letGo(_ page: NSView) {
        guard parting === page else { return }
        parting = nil
        // On a call with nothing to float it stays, as any call does here:
        // taken out, a call site's picture froze for the others (`calls`).
        if page.superview === self, page !== wanted, Self.onCall(page) { return hold(page) }
        if page.superview === self, page !== wanted {
            // The keys first, or WebKit keeps the password lock (#693).
            SecureInput.resign(page)
            page.removeFromSuperview()
            SecureInput.scheduleRelease()
        }
        page.alphaValue = 1
    }

    /// The Web Inspector each page off show had docked beside it. WebKit
    /// docks it once, on show; a page coming back without it was laid out
    /// short, beside an empty space. Weak both ways: a closed tab's page
    /// takes its entry with it, and an inspector is kept by WebKit while it
    /// is open, never by this.
    private static let docks = NSMapTable<NSView, NSView>.weakToWeakObjects()

    /// The space's colour, for the glow under a page with nothing to show
    /// yet (Hearth).
    var tint: Color? {
        didSet { if tint != oldValue { hearth?.look() } }
    }
    private var hearth: HearthKeeper? { (wanted as? PageView)?.hearth }

    /// Round, as the page's card is (see CardEdge): the web view is cut to
    /// the corners by this view's own layer, which a clip of SwiftUI's isn't
    /// always carried down to.
    var corner: CGFloat = 0 {
        didSet {
            guard corner != oldValue, !cardDriven else { return }
            if leans { return applyCard() }
            wantsLayer = true
            layer?.cornerRadius = corner
            layer?.maskedCorners = roundCorners
            layer?.cornerCurve = .continuous
            layer?.masksToBounds = corner > 0
        }
    }

    /// The window's page card, once the window drives it (ContentView's
    /// CardClip): the card can be smaller than the page while ⌘S moves the
    /// column, the page laid out once at its new size and the card closing
    /// in or opening out over it, and a clip of SwiftUI's never reached the
    /// web view, which ran past the window's edge with its round corners.
    /// So the card is cut here, frame by frame: by the layer's own round
    /// corners when it is the whole page, as at rest, and by a mask its
    /// size, from the page's top corner, while it is smaller.
    private var cardDriven = false
    /// The card's size, asked whenever this view is cut to it; nil is the
    /// card at rest, the whole of the page.
    private var cardSize: (() -> CGSize)?
    /// How much smaller than this view the card is, across and down.
    private var cardShort = CGSize.zero
    private var cardCorner: CGFloat = 0
    /// How much of the page's top the bars cover, brought down over it in
    /// full screen (FullScreenReveal): cut away rather than the page moved
    /// or laid out again, so it stays where it is under them (#449).
    private(set) var cardCut: CGFloat = 0
    /// Made once and kept: no layer is made while the card moves.
    private lazy var cardMask: CALayer = {
        let mask = CALayer()
        mask.backgroundColor = NSColor.black.cgColor
        mask.cornerCurve = .continuous
        return mask
    }()

    func clip(card: (() -> CGSize)?, corner: CGFloat, squareTop: Bool = false, centred: Bool = true, cut: CGFloat = 0,
              at: CGPoint? = nil) {
        cardDriven = true
        cardCentred = centred
        cardFrom = at?.x
        cardDown = at?.y ?? 0
        squaresTop = squareTop
        cardSize = card
        cardShort = .zero
        cardCorner = corner
        cardCut = max(0, cut)
        // Cut once this view is laid out in this same pass, where it is
        // put for this frame: cut before, under Reduce Motion, the page was
        // cut to its new card a frame before it moved there.
        needsLayout = true
    }

    /// Cut by a stage of two pages, which works out each page's share, and
    /// how far `from` the page's leading edge what is left of it begins.
    /// Left to lie in the page's middle, a page cut on one side alone — the
    /// column's edge held, or the far page of two — lost half the cut from
    /// each side: a strip of it stayed under the column, and on glass, with
    /// the column on the right, showed through it (ColumnDragTests).
    func clip(short: CGSize, corner: CGFloat, from leading: CGFloat, cut: CGFloat = 0) {
        cardDriven = true
        cardSize = nil
        cardShort = short
        cardFrom = leading
        cardDown = 0
        cardCorner = corner
        cardCut = max(0, cut)
        applyCard()
    }

    /// Round at the foot alone, under the address row (CardClip.squareTop).
    var squaresTop = false
    /// The rows above are in the page's colour (PaneStage.joined): square at
    /// the top against them, whatever the window's card last said.
    var joined = false {
        didSet {
            guard joined != oldValue else { return }
            // Now, card or no card: in a window that hasn't moved since it
            // opened, the card may have said nothing yet (CardClip's Rider,
            // told before it had a window), and applyCard does nothing.
            wantsLayer = true
            layer?.maskedCorners = roundCorners
            needsLayout = true
        }
    }
    /// A bar lies right along the page's top. A page that leans is square
    /// against it: moved out from under the bar's end, a round corner left
    /// a wedge of the window's ground between the two, at both ends.
    var barsAbove = false {
        didSet { if leans, barsAbove != oldValue { needsLayout = true } }
    }
    /// The card in this view's middle across, or from its leading edge
    /// (CardClip.centred).
    private var cardCentred = true
    /// Where the card begins across, said by a stage of two pages, or
    /// by ⌘S holding the page (CardClip.laid).
    private var cardFrom: CGFloat?
    /// How far down from the page's top the card begins: ⌘S holding the
    /// page (CardClip.laid), the card's top on its way to the window's.
    private var cardDown: CGFloat = 0
    private var roundCorners: CACornerMask {
        guard squaresTop || joined || leans && barsAbove else { return [.layerMinXMinYCorner, .layerMaxXMinYCorner, .layerMinXMaxYCorner, .layerMaxXMaxYCorner] }
        return isFlipped ? [.layerMinXMaxYCorner, .layerMaxXMaxYCorner] : [.layerMinXMinYCorner, .layerMaxXMinYCorner]
    }

    private func applyCard() {
        guard cardDriven || leaned else { return }
        if let card = cardSize?() {
            cardShort = CGSize(width: max(0, bounds.width - card.width), height: max(0, bounds.height - card.height))
        }
        wantsLayer = true
        guard let layer else { return }
        let corner = cardDriven ? cardCorner : self.corner
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        if !leans, cardShort.width < 0.25, cardShort.height < 0.25, cardCut < 0.25, abs(cardFrom ?? 0) < 0.25, abs(cardDown) < 0.25 {
            if layer.mask != nil { layer.mask = nil }
            layer.cornerRadius = corner
            layer.maskedCorners = roundCorners
            layer.cornerCurve = .continuous
            layer.masksToBounds = corner > 0 || pinned.clipsStage || slides
        } else {
            layer.cornerRadius = 0
            layer.masksToBounds = false
            let size = CGSize(width: max(0, bounds.width - cardShort.width),
                              height: max(0, bounds.height - cardShort.height - cardCut))
            // Held by ⌘S, the card's top is where it is, down from the
            // page's (cardDown), not at it.
            let top = cardDown + cardCut
            cardMask.cornerRadius = leanCorner(corner, at: lean)
            cardMask.maskedCorners = leanCorners(corner)
            // In the page's middle across: that is where the card is, the
            // page wider than it carried to stay centred in it (ContentView's
            // offsets). At its top down, as the page's top is the card's,
            // less what the bars cover.
            // The page leaning takes its own share of the card's near side.
            let card = CGRect(x: cardFrom ?? (cardCentred ? cardShort.width / 2 : 0),
                              y: isFlipped ? top : bounds.height - top - size.height,
                              width: size.width, height: size.height)
            // Said where the page is, not where it is seen: what moves a
            // layer's sublayers (stretch) moves its mask as well.
            cardMask.frame = leant(card).offsetBy(dx: -lean, dy: 0)
            if layer.mask !== cardMask { layer.mask = cardMask }
            if leans { leanEdge.frame = cardMask.frame }
        }
        CATransaction.commit()
    }

    override func layout() {
        super.layout()
        applyCard()
        settle()
    }

    /// A key the page didn't use, stopped here. WebKit gives such a key back
    /// to the view's superclass, which walks it up from the page, and the
    /// page's own view never sees it again: nothing in PageView is asked.
    /// Nothing above a page wants a plain key either, since Search's own are
    /// taken by the window's key monitor before the page sees them and the
    /// menus take theirs as key equivalents, so it goes all the way up and
    /// falls off the end of the responder chain, where macOS plays its
    /// "can't do that" sound. A page that reads the arrows itself without
    /// taking them from the page, as a game or a map does, beeped on every
    /// press (#402); Safari keeps them quiet. The stage is the page's frame,
    /// and the first thing of ours the key meets, so it stops here.
    override func keyDown(with event: NSEvent) {
        guard wanted != nil else { return super.keyDown(with: event) }
    }

    /// The page here is about to be another stage's, and this one is on its
    /// way out: it doesn't put that right at its next layout, nor when
    /// SwiftUI feeds it the page again on the way. Either took the page back
    /// and out of the window with it, and left a blank tab (Browser.landPeek).
    func handOver(_ page: NSView) {
        gone = page
        if wanted === page { wanted = nil }
    }
    private weak var gone: NSView?

    func show(_ page: NSView?) {
        let page = page != nil && page === gone ? nil : page
        if let page, page === parting {
            parting = nil
            page.alphaValue = 1
        }
        if let page, page === landing || page === awayFromHere {
            landing = nil
            landingSince = nil
            awayFromHere = nil
        }
        if let leaving = wanted, leaving !== page, let dock = subviews.first(where: Self.isInspector) {
            Self.docks.setObject(dock, forKey: leaving)
            dock.removeFromSuperview()
        }
        let chosen = page !== wanted
        if chosen { standUp() }
        if chosen, let leaving = wanted as? WKWebView, leaving.fullscreenState != .notInFullscreen,
           subviews.contains(where: Self.isPlaceholder) {
            leftFullScreen = leaving
            awayFromHere = leaving
        }
        if leftFullScreen?.fullscreenState == .notInFullscreen { leftFullScreen = nil }
        wanted = page
        if chosen {
            let clipped = pinned.clipsStage
            pinned.newPage()
            if clipped { applyCard() }
            bringHome()
        }
        settle()
    }

    /// The page wanted here, if WebKit's full-screen window has it and
    /// another tab was shown here in the meantime: its placeholder, kept
    /// under that tab, is all there is of it here. Or none is left at all.
    private var stranded: WKWebView? {
        guard let web = wanted as? WKWebView, web.fullscreenState != .notInFullscreen,
              web.superview !== self else { return nil }
        guard web === leftFullScreen || !subviews.contains(where: Self.isPlaceholder) else { return nil }
        return web
    }

    /// A tab whose video is still full screen in a Space of its own, chosen
    /// again from another tab. The window's chrome steps aside for a page
    /// filling the screen (see Tab.immersed), and here there is nothing to
    /// show and, with the column gone, nothing left to click. So the column
    /// stays whatever becomes of the video, and the page is taken back here
    /// once WebKit has let go of it, whenever that is.
    private func bringHome() {
        homecoming = nil
        guard let web = stranded else { return }
        homecoming = web.observe(\.fullscreenState, options: [.new]) { [weak self] web, _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                switch web.fullscreenState {
                case .notInFullscreen:
                    self.homecoming = nil
                    if self.leftFullScreen === web { self.leftFullScreen = nil }
                    self.settle()
                    // WebKit gave the keys back to a page in no window.
                    if let window = self.window, web.superview === self, window.firstResponder === window {
                        window.makeFirstResponder(web)
                    }
                case .inFullscreen:
                    // Chosen while still on its way in: only now is it there
                    // to come back from.
                    self.release(web)
                default:
                    break
                }
            }
        }
        release(web)
    }

    /// The column back, after this layout. And full screen ended, if it was
    /// from this window that the tab was chosen: from the video's own Space,
    /// a link it opened or a popup closing itself lands on the same tab, with
    /// the video still being watched, and it stays until it is left.
    private func release(_ web: WKWebView) {
        DispatchQueue.main.async { [weak self] in
            guard let self, self.stranded === web else { return }
            self.chromeBack(web)
            if self.window?.isKeyWindow == true { self.endFullScreen(web) }
        }
    }

    private func settle() {
        // A video filling the screen has its page lent to WebKit's own
        // window, with a placeholder left here in its place. The chrome
        // stepping aside lays this stage out again in that same moment, and
        // taking the page back then left the screen black with the sound
        // still playing. WebKit puts it back itself on the way out, at the
        // placeholder's frame: kept at this stage's size, the chrome having
        // come back before that (see Tab.immersed), the page comes home at
        // its own size and is laid out once.
        if let web = wanted as? WKWebView, web.fullscreenState != .notInFullscreen {
            // ⌘S's slide has no more to do with a page WebKit has taken:
            // its clip and its place are WebKit's until it is back.
            standUp()
            let clipped = pinned.clipsStage
            pinned.letGo(rest: nil)
            if clipped { applyCard() }
            for view in subviews where view !== web && Self.isPlaceholder(view) && view.frame != bounds {
                view.frame = bounds
            }
            // Nothing of its own here: the last tab's page, left as it was,
            // stood at its old size in a stage grown to the whole window,
            // with an empty band beside it where the column had been. Nor
            // the tab shown in front of it while it filled the screen.
            if homecoming != nil || Shared.prefs.keepsWindow { clearUnwanted() }
            return
        }

        clearUnwanted()
        placeWanted()
        hearth?.look()
    }

    /// Anything here that isn't wanted, out. Only ever what is actually
    /// ours: a page may be somewhere else on purpose. Except the Web
    /// Inspector docked beside the page: WebKit puts it here, next to the
    /// web view, and shrinks the page to make room. Taken out on the next
    /// resize, it left the page shrunk beside nothing (#91).
    private func clearUnwanted() {
        let docked = inspecting
        // A placeholder is only ever kept for a page still on its way into,
        // in or out of full screen: where WebKit brings it home. With none
        // such, nor a page just home that WebKit is still painting, it is a
        // picture left behind, whatever path left it, and it goes.
        let overdue = landingOverdue
        let homeHere = awayFromHere.map { $0.superview === self } ?? false
        let stale = !anyPageAway() && (!homeHere || overdue)
        var landed = false
        for view in subviews where view !== wanted && !(docked && Self.isInspector(view)) {
            if Self.isPlaceholder(view), stale {
                view.removeFromSuperview()
                continue
            }
            // Another tab in front while this page fills the screen: WebKit
            // brings the page home to its placeholder, so that stays, under
            // the tab in front, and so does the page on its way back. Taken
            // away, it left WebKit nowhere to put the page as it came out of
            // full screen — ⌃Tab and ⌘1–⌘9 end it as they leave (#1042) —
            // and the tab came back white, the video out of it (idea 936).
            // Once home it is put away as any tab behind is (see the
            // fullscreenState watch in Tab.build).
            if Self.isPlaceholder(view) { continue }
            if let glow = view as? Hearth, glow === hearth?.glow { continue }
            if let cover = view as? FoldCover, cover === pinned.ghost || pinned.covers.contains(cover) { continue }
            if let page = view as? WKWebView, page.fullscreenState != .notInFullscreen { continue }
            // Unseen, and still drawn: WebKit asks whether its view is in a
            // window and not hidden, not whether anything shows of it.
            // Without the keys, as a page kept for its call is.
            if view === parting {
                SecureInput.resign(view)
                view.alphaValue = 0
                SecureInput.scheduleRelease()
                continue
            }
            if Self.onCall(view) {
                hold(view)
                continue
            }
            // Home from full screen behind the tab on show, its placeholder
            // still here: left in the window, unseen, to paint (see landing).
            if let page = view as? WKWebView, page === awayFromHere, subviews.contains(where: Self.isPlaceholder), !overdue {
                land(page)
                continue
            }
            if view === landing { landed = true; landing = nil; landingSince = nil }
            if view === awayFromHere { awayFromHere = nil }
            // The keys first: out of the window, WebKit never hears the
            // page lost them and keeps the password lock on (#693).
            SecureInput.resign(view)
            view.removeFromSuperview()
            SecureInput.scheduleRelease()
        }
        // WebKit gave the keys back to the page that came home; gone again,
        // they go to the page on show.
        if landed, let window, let wanted, wanted.superview === self, window.firstResponder === window {
            window.makeFirstResponder(wanted)
        }
        // Calls that ended, or pages that went elsewhere, are watched no more.
        for (key, watch) in calls {
            guard let web = watch.web, web.superview === self, web !== wanted, Self.onCall(web) else {
                watch.stop()
                calls[key] = nil
                continue
            }
        }
    }

    private func placeWanted() {
        guard let wanted, window != nil else { return }
        let docked = inspecting
        if wanted.superview === self, wanted.alphaValue == 0, wanted !== parting,
           (wanted as? PageView)?.unpainted != true {
            // Back from being kept for its call: seen again, and over the
            // others — the order of a view's subviews, changed without
            // taking anything out of the window.
            wanted.alphaValue = 1
            sortSubviews({ a, b, context in
                guard let context else { return .orderedSame }
                let front = Unmanaged<NSView>.fromOpaque(context).takeUnretainedValue()
                if a === front { return .orderedDescending }
                if b === front { return .orderedAscending }
                return .orderedSame
            }, context: Unmanaged.passUnretained(wanted).toOpaque())
        }
        if wanted.superview !== self {
            // A web view can have only one superview, so taking it back is how
            // it is taken back.
            wanted.removeFromSuperview()
            // Seen — unless it has yet to draw, and would be seen white.
            wanted.alphaValue = (wanted as? PageView)?.unpainted == true ? 0 : 1
            addSubview(wanted)
            if docked, let dock = Self.docks.object(forKey: wanted) {
                addSubview(dock, positioned: .below, relativeTo: wanted)
            }
            Self.docks.removeObject(forKey: wanted)
            // Full size, which WebKit, with its inspector back, cuts down to
            // make room for it again at the stage's size now.
            wanted.frame = bounds
            // A web view coming back into a window sometimes keeps the last
            // picture it had — which, after a while out of one, is nothing.
            // Asking it to draw again is cheap and is what brings it back.
            wanted.needsLayout = true
            wanted.needsDisplay = true
            wanted.layer?.setNeedsDisplay()
        }
        // With the inspector docked, WebKit lays the page and it out side by
        // side as this view changes size; setting the page's frame here would
        // cover the inspector.
        if !(docked && subviews.contains(where: Self.isInspector)),
           let web = wanted as? WKWebView, let device = DevMode.shared.device(for: web) {
            // A device's size, in Developer Mode (DevEmulation): in the
            // middle across, from the top, no larger than the stage.
            stretch(1)
            pinned.dropGhost()
            endRide()
            _ = pinned.letGo(rest: nil)
            let size = CGSize(width: min(device.width, bounds.width), height: min(device.height, bounds.height))
            let scale = window?.backingScaleFactor ?? 2
            let x = ((bounds.width - size.width) / 2 * scale).rounded() / scale
            wanted.frame = CGRect(x: x, y: isFlipped ? 0 : bounds.height - size.height, width: size.width, height: size.height)
        } else if !(docked && subviews.contains(where: Self.isInspector)) {
            let clipped = pinned.clipsStage
            var across: CGFloat = 1
            if let riding, let web = wanted as? WKWebView,
               let place = pinned.place(web, in: self, riding: riding, landed: landed) {
                across = place.stretch
                // From the top, as WebKit draws it.
                web.frame = CGRect(x: place.shift, y: isFlipped ? 0 : bounds.height - place.size.height,
                                   width: place.size.width, height: place.size.height)
            } else {
                endRide()
                let shift = pinned.place(wanted as? WKWebView, in: self)
                wanted.frame = bounds.offsetBy(dx: shift, dy: 0)
            }
            stretch(across)
            if pinned.clipsStage != clipped { applyCard() }
        } else {
            stretch(1)
            pinned.dropGhost()
            endRide()
            pinned.letGo(rest: nil)
        }
    }

    /// The page's drawing, and its old one over it, as wide as this stage
    /// (PageRide.layout), from its leading edge. On the layers under this
    /// view's own, whose corners and cut stay the card's; AppKit keeps the
    /// web view's own transform.
    private func stretch(_ across: CGFloat) {
        guard let layer else { return }
        var fit = CATransform3DIdentity
        if across != 1 {
            fit = CATransform3DMakeScale(across, 1, 1)
            // About the layer's anchor, so back to its leading edge.
            fit.m41 = layer.anchorPoint.x * layer.bounds.width * (across - 1)
        }
        // And as far as a swipe has it leaning.
        fit.m41 += lean
        guard !CATransform3DEqualToTransform(fit, layer.sublayerTransform) else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer.sublayerTransform = fit
        CATransaction.commit()
    }

    // MARK: - leaning under a swipe

    /// How far the page is moved from its place by a sideways swipe over it
    /// (Pull.lean): right going back, left going forward, nought upright.
    ///
    /// The page's layers are moved under this view's own, which stays, so
    /// nothing is laid out, WebKit draws nothing again and a click lands
    /// where it did. What is seen of the card is cut to match (`cardMask`):
    /// its near side goes with the page, corners and hairline and all, with
    /// the window's ground behind it, and its far side stays where it is,
    /// the page sliding under it. Nothing reaches the window's edge, or the
    /// page beside it.
    ///
    /// It is always where the fingers have it. What must not be seen to
    /// jump (the first step, by when they can be thirty points on their way,
    /// and letting go) is laid over that and runs down to nothing by itself
    /// (Motion.leftover), so a swipe in the middle of a page's way back
    /// takes it up from where it is.
    private(set) var lean: CGFloat = 0
    /// Which way it leans, or last did.
    private var leansRight = true
    /// How many moves back to its place, or out of it, are still running,
    /// and how many times it was put upright without one: a move of before
    /// that ends unheard.
    private var leaning = 0
    private var leanRound = 0
    /// Out of its place, or still on its way back.
    var leans: Bool { lean != 0 || leaning > 0 }
    /// It has leaned at least once: this view's corners are then put back
    /// by applyCard, whoever set them first.
    private var leaned = false
    /// Told as it starts to lean, and once it is back: what is behind the
    /// page is its stage's and the window's.
    var onLeans: (() -> Void)?
    /// The ground behind a page yet to draw is this view's meanwhile, cut
    /// with it: the stage's own is as large as the whole card.
    private var groundedForLean = false

    /// The ground under the page is this view's own, at rest too, where
    /// nothing else gives it one (a small window's).
    var grounded = false {
        didSet { if grounded != oldValue { drawGround() } }
    }
    private func drawGround() {
        wantsLayer = true
        effectiveAppearance.performAsCurrentDrawingAppearance {
            layer?.backgroundColor = grounded || groundedForLean ? Palette.NS.ground.cgColor : nil
        }
    }
    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        if grounded || groundedForLean { drawGround() }
    }

    /// The hairline round the page's card, its stage's to say (PaneStage):
    /// this view's border, or while the page leans a layer's that goes along.
    var hairline: CGFloat = 0 {
        didSet { drawHairline() }
    }
    private lazy var leanEdge: CALayer = {
        let edge = CALayer()
        edge.cornerCurve = .continuous
        edge.zPosition = 1
        return edge
    }()

    private func drawHairline() {
        layer?.borderWidth = leans ? 0 : hairline
        guard leans, let layer else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        leanEdge.borderWidth = hairline
        leanEdge.borderColor = layer.borderColor
        leanEdge.cornerRadius = cardMask.cornerRadius
        leanEdge.maskedCorners = cardMask.maskedCorners
        if leanEdge.superlayer !== layer { layer.addSublayer(leanEdge) }
        CATransaction.commit()
    }

    /// What is seen of `card` with the page leaning: less on the side it
    /// leans from.
    private func leant(_ card: CGRect) -> CGRect {
        CGRect(x: card.minX + max(0, lean), y: card.minY, width: max(0, card.width - abs(lean)), height: card.height)
    }

    /// The card's corners. Edge to edge the page has none, and is given
    /// some as it comes in from the window's side, on that side alone.
    private func leanCorner(_ corner: CGFloat, at lean: CGFloat) -> CGFloat {
        corner > 0 || !leans ? corner : min(Metrics.cardRadius, abs(lean))
    }
    private func leanCorners(_ corner: CGFloat) -> CACornerMask {
        guard corner == 0, leans else { return roundCorners }
        return roundCorners.intersection(leansRight ? [.layerMinXMinYCorner, .layerMinXMaxYCorner]
                                                    : [.layerMaxXMinYCorner, .layerMaxXMaxYCorner])
    }

    /// The page here doesn't lean: its card lies on another page, not on
    /// the window's ground, and would only show a strip of itself (Peek).
    var steady = false

    /// Whether `page` is the one on show, not one kept here unseen.
    func shows(_ page: NSView) -> Bool { page === wanted }

    func lean(by asked: CGFloat) {
        // On whole pixels, as the column's slide is: between them the page
        // is resampled, its text soft for as long as it is held there.
        let scale = window?.backingScaleFactor ?? 2
        // ⌘S has the page (PageRide): it goes along standing up.
        let to = riding == nil && window != nil && !steady ? (asked * scale).rounded() / scale : 0
        guard to != lean else { return }
        let from = lean, starts = !leans
        // The fingers' own, with nothing between, but for the first step
        // and the last.
        let kind: Motion.Kind? = to == 0 ? .settle : from == 0 ? .quick : nil
        let eased = kind.map { Motion.duration($0) > 0 } ?? false
        lean = to
        leaned = true
        if to != 0 { leansRight = to > 0 }
        // Counted before anything is put in its place: on its way back it
        // still leans, and is cut as it does.
        if eased { leaning += 1 }
        if starts { startLeaning() }
        applyCard()
        stretch(stretched)
        drawHairline()
        if eased, let kind { ease(from: from, kind) } else if !leans { stopLeaning() }
    }

    /// Upright at once, with no way back to see: another page here, or this
    /// one on its way to another window.
    private func standUp() {
        guard leans else { return }
        lean = 0
        leaning = 0
        leanRound += 1
        for part in [layer, cardMask, leanEdge] {
            for key in part?.animationKeys() ?? [] where key.hasPrefix("lean ") { part?.removeAnimation(forKey: key) }
        }
        stopLeaning()
    }

    private func startLeaning() {
        // Unless it has one already (PaneStage.backPages).
        if layer?.backgroundColor == nil {
            groundedForLean = true
            drawGround()
        }
        onLeans?()
    }

    private func stopLeaning() {
        if groundedForLean {
            groundedForLean = false
            drawGround()
        }
        leanEdge.removeFromSuperlayer()
        applyCard()
        stretch(stretched)
        drawHairline()
        onLeans?()
    }

    /// What is left of the way from `from` to where the page is put now,
    /// laid over all that moves with it.
    private func ease(from: CGFloat, _ kind: Motion.Kind) {
        // Each side by itself: set off one way while still on its way back
        // from the other, the page is cut a little on both.
        let left = max(0, from) - max(0, lean), right = min(0, from) - min(0, lean)
        let corner = cardDriven ? cardCorner : self.corner
        let round = leanCorner(corner, at: from) - leanCorner(corner, at: lean)
        // The page, and with it its cut and its hairline (applyCard).
        let parts: [(CALayer?, String, CGFloat)] = [
            (layer, "sublayerTransform.translation.x", left + right),
            (cardMask, "position.x", -(left + right) / 2),
            (cardMask, "bounds.size.width", right - left),
            (cardMask, "cornerRadius", round),
            (leanEdge, "position.x", -(left + right) / 2),
            (leanEdge, "bounds.size.width", right - left),
            (leanEdge, "cornerRadius", round),
        ]
        leanMoves += 1
        let turn = leanRound
        CATransaction.begin()
        CATransaction.setCompletionBlock { [weak self] in
            MainActor.assumeIsolated {
                guard let self, self.leanRound == turn else { return }
                self.leaning -= 1
                if !self.leans { self.stopLeaning() }
            }
        }
        for (part, path, left) in parts {
            guard let move = Motion.leftover(left, of: path, kind) else { continue }
            part?.add(move, forKey: "lean \(leanMoves) \(path)")
        }
        CATransaction.commit()
    }
    /// Counts them, so that each has a key of its own and none takes
    /// another's place.
    private var leanMoves = 0

    /// How much the page is stretched across just now.
    var stretched: CGFloat { layer?.sublayerTransform.m11 ?? 1 }
    /// The page's old drawing while it is over the page.
    var ghost: PageGhost? { pinned.ghost.flatMap { $0.superview === self ? $0 : nil } }

    /// The page's last drawing where it belongs while WebKit draws it at
    /// a new size (PinnedDrawing).
    private lazy var pinned: PinnedDrawing = {
        let pinned = PinnedDrawing()
        // Through settle: a page lent to WebKit's full screen stays there.
        pinned.moved = { [weak self] in self?.settle() }
        return pinned
    }()

    /// ⌘S's slide taking the page along, and whether the column has landed:
    /// kept after that until WebKit has drawn the page at its size.
    private var riding: PageRide?
    private var landed: CFTimeInterval?

    func ride(_ ride: PageRide?) {
        if let ride {
            if lean != 0 { lean(by: 0) }
            // Turned back on the way, laid out whole: the pointer left the
            // window's edge before the column was out, or came back to it.
            if riding == nil || landed != nil || (ride.whole && riding?.goal != ride.goal) {
                pinned.startRide(growing: ride.goal.width > bounds.width, whole: ride.whole,
                                 fresh: riding == nil || landed != nil)
            }
            riding = ride
            landed = nil
            needsLayout = true
        } else if riding != nil, landed == nil {
            riding?.left = 0
            landed = CACurrentMediaTime()
            if !(wanted is WKWebView) { endRide() }
            needsLayout = true
            // A page that draws nothing more wakes nothing to give it up.
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.05) { [weak self] in
                guard let self, self.riding != nil, self.landed != nil else { return }
                self.needsLayout = true
            }
        }
    }

    /// Over, the column landed and the page drawn: what is kept unseen here
    /// (`hold`) takes its size now.
    private func endRide() {
        guard landed != nil, riding != nil else { return }
        riding = nil
        if !calls.isEmpty { needsLayout = true }
    }

    /// How far across the page is kept from its place (PinnedDrawing).
    var pinnedShift: CGFloat { pinned.shift }

    /// A page on a call, kept: unseen, at the stage's size, and never the
    /// one the keys go to. Out of the window, a page loses the keys by
    /// itself; kept in it, a page that had them would go on taking what
    /// you type in the tab in front.
    private func hold(_ view: NSView) {
        view.alphaValue = 0
        // Unseen, it has no part in ⌘S's slide: its size once, after it.
        if riding == nil, !(inspecting && subviews.contains(where: Self.isInspector)) { view.frame = bounds }
        SecureInput.resign(view)
        SecureInput.scheduleRelease()
        let key = ObjectIdentifier(view)
        guard calls[key]?.web !== view, let web = view as? WKWebView else { return }
        calls[key]?.stop()
        calls[key] = CallWatch(web) { [weak self] in self?.settle() }
    }

    /// A page come home from full screen, kept: unseen, and never the one
    /// the keys or a click go to. Looked at again once its time is up.
    private func land(_ page: WKWebView) {
        page.alphaValue = 0
        if let window, let responder = window.firstResponder as? NSView,
           responder === page || responder.isDescendant(of: page) {
            if let wanted, wanted.superview === self { window.makeFirstResponder(wanted) } else { window.makeFirstResponder(nil) }
        }
        guard landing !== page else { return }
        landing = page
        landingSince = Date()
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.landingLimit + 0.05) { [weak self] in
            self?.needsLayout = true
        }
    }

    /// Whether any tab's page is in, or on its way into or out of, WebKit's
    /// full screen: the only time a placeholder stands for something. A
    /// closed tab's page is no tab's: its placeholder stood for nothing, and
    /// stayed under every blank tab until Search was quit. The tests' too.
    var anyPageAway: () -> Bool = {
        Browsers.all.contains { $0.tabs.contains { ($0.built?.fullscreenState ?? .notInFullscreen) != .notInFullscreen } }
    }

    /// Whether the page come home has waited too long for WebKit.
    private var landingOverdue: Bool {
        guard let landingSince else { return false }
        return Date().timeIntervalSince(landingSince) >= Self.landingLimit
    }

    /// WebKit's placeholder gone: the page that came home is put away. The
    /// page itself gone: said, while it is still drawn (losing).
    override func willRemoveSubview(_ subview: NSView) {
        super.willRemoveSubview(subview)
        // Taken from here in the middle of a swipe: it leaves upright.
        if subview === wanted { standUp() }
        // Not while this stage itself goes: a view being let go of takes its
        // subviews out, and can't be referred to, even weakly, any more.
        guard window != nil else { return }
        if subview === wanted { losing?(subview) }
        guard Self.isPlaceholder(subview) else { return }
        DispatchQueue.main.async { [weak self] in self?.needsLayout = true }
    }

    /// Nothing reaches a page kept unseen: a click, a scroll or a drop
    /// there goes to the page on show.
    override func hitTest(_ point: NSPoint) -> NSView? {
        let hit = super.hitTest(point)
        if let parting, let hit, hit === parting || hit.isDescendant(of: parting) { return nil }
        if let landing, landing !== wanted, let hit, hit === landing || hit.isDescendant(of: landing) {
            guard let wanted, wanted.superview === self else { return nil }
            return wanted.hitTest(convert(point, from: superview))
        }
        if let hit, let held = subviews.first(where: { holdsCall($0) && (hit === $0 || hit.isDescendant(of: $0)) }),
           held !== wanted {
            guard let wanted, wanted.superview === self else { return nil }
            return wanted.hitTest(convert(point, from: superview))
        }
        return hit
    }

    /// Whether the page on show has its Web Inspector up. WebKit answers only
    /// through names outside its public framework, asked for before use (see
    /// Inspector.swift).
    private var inspecting: Bool {
        guard let web = wanted as? WKWebView else { return false }
        let get = NSSelectorFromString("_inspector")
        guard web.responds(to: get), let inspector = web.perform(get)?.takeUnretainedValue() as? NSObject else { return false }
        let visible = NSSelectorFromString("isVisible")
        guard inspector.responds(to: visible) else { return false }
        typealias Getter = @convention(c) (AnyObject, Selector) -> Bool
        return unsafeBitCast(inspector.method(for: visible), to: Getter.self)(inspector, visible)
    }

    /// What WebKit leaves in a page's place while it fills the screen.
    private static func isPlaceholder(_ view: NSView) -> Bool {
        String(describing: type(of: view)).contains("FullScreenPlaceholder")
    }

    private static func isInspector(_ view: NSView) -> Bool {
        String(describing: type(of: view)).hasPrefix("WKInspector")
    }
}

/// Tells a stage when a page it keeps for its call stops capturing, so the
/// page leaves the window as any tab behind does. WebKit's camera and
/// microphone states are public and observable; its screen's is asked for
/// by name, only where it answers to it.
final class CallWatch: NSObject {
    private static let keys = ["cameraCaptureState", "microphoneCaptureState", "_displayCaptureState"]
    private(set) weak var web: WKWebView?
    private var watching: [String] = []
    private let changed: () -> Void

    init(_ web: WKWebView, changed: @escaping () -> Void) {
        self.web = web
        self.changed = changed
        super.init()
        for key in Self.keys where key.hasPrefix("_") == false || web.responds(to: NSSelectorFromString(key)) {
            web.addObserver(self, forKeyPath: key, options: [], context: nil)
            watching.append(key)
        }
    }

    func stop() {
        if let web { for key in watching { web.removeObserver(self, forKeyPath: key) } }
        watching = []
    }

    deinit { stop() }

    override func observeValue(forKeyPath keyPath: String?, of object: Any?,
                               change: [NSKeyValueChangeKey: Any]?, context: UnsafeMutableRawPointer?) {
        DispatchQueue.main.async { [weak self] in self?.changed() }
    }
}

/// What there is to say when the page never came. One line, and the only thing
/// worth offering — another go. A second line in the message is a hint,
/// drawn smaller under it.
struct Trouble: View {
    let message: String
    /// The page it is about and the window it is in: without one, a small
    /// window's, what went wrong and a way to ask again.
    var tab: Tab?
    var browser: Browser?
    /// The Wi-Fi is holding the page until you sign in, here
    /// (CaptivePortal.swift): said in place of the failure it caused.
    var signIn: URL?
    let retry: () -> Void

    @State private var detailed = false

    private var host: String? { tab?.shownURL?.host().map(Address.withoutWWW) }
    private var code: Int { tab?.failureCode ?? 0 }
    private var offline: Bool { code == NSURLErrorNotConnectedToInternet }
    /// Waiting for a dev server on this Mac to answer (DevServerWait).
    private var waiting: Bool { message == DevServerWaitPolicy.waiting }
    /// The server waited for, by its host and port: localhost:3000.
    private var server: String {
        guard let url = tab?.shownURL, let host = url.host() else { return host ?? "the server" }
        return url.port.map { "\(host):\($0)" } ?? host
    }
    /// The message's own lines: a second one is a hint (DNSRetryPolicy).
    private var lines: [String] { message.split(separator: "\n", maxSplits: 1).map(String.init) }

    /// What happened, said of the site where it is the site's.
    private var title: String {
        if signIn != nil { return "This Wi-Fi wants you to sign in" }
        if waiting { return "Waiting for \(server)" }
        guard let host else { return lines.first ?? message }
        switch code {
        case NSURLErrorCannotFindHost, NSURLErrorDNSLookupFailed: return "Couldn’t find \(host)"
        case NSURLErrorNotConnectedToInternet: return "No connection"
        case NSURLErrorNetworkConnectionLost: return "The connection was lost"
        case NSURLErrorTimedOut: return "\(host) isn’t answering"
        case NSURLErrorCannotConnectToHost: return "\(host) refused the connection"
        case NSURLErrorSecureConnectionFailed, NSURLErrorServerCertificateUntrusted: return "The connection to \(host) isn’t secure"
        case Browser.blockedCode: return "An ad blocker stopped \(host)"
        default: return message
        }
    }

    private var detail: String? {
        if signIn != nil {
            return "It’s holding \(host ?? "this page") until you do. Once you’re signed in, try again."
        }
        if waiting { return "Its dev server isn’t answering. The page loads by itself as soon as it does." }
        guard host != nil else { return lines.count > 1 ? lines[1] : nil }
        switch code {
        // Tried again by itself in a moment (DNSRetry), and said so.
        case NSURLErrorCannotFindHost where message == DNSRetryPolicy.trying,
             NSURLErrorDNSLookupFailed where message == DNSRetryPolicy.trying: return "Trying again…"
        case NSURLErrorCannotFindHost, NSURLErrorDNSLookupFailed: return "Check the address for a mistake, or look for the site on the web."
        case NSURLErrorNotConnectedToInternet: return "Your Mac isn’t connected to the internet."
        case NSURLErrorNetworkConnectionLost: return "It was cut off while the page was on its way."
        case NSURLErrorTimedOut: return "The site is down or too busy to reply."
        case NSURLErrorCannotConnectToHost: return "The site’s server is there, and isn’t taking visits."
        case NSURLErrorSecureConnectionFailed, NSURLErrorServerCertificateUntrusted: return "Lun didn’t open it: what you send could be read on the way."
        // The way on, where there is one: not in a private tab or a small
        // window, nor for what an extension stopped.
        case Browser.blockedCode:
            guard let tab, let browser, let site = SiteCard.blockerHost(tab, browser), !Shield.shared.isPaused(on: site) else { return nil }
            return "To open it anyway, click its tab and turn off Block Ads and Trackers."
        default: return nil
        }
    }

    /// What the site's end of the way says, where the failure is the site's.
    private var verdict: String? {
        if signIn != nil { return "Held back" }
        // Nothing of the way to say: the server is on this Mac.
        if waiting { return nil }
        switch code {
        case NSURLErrorCannotFindHost, NSURLErrorDNSLookupFailed: return "Not found"
        case NSURLErrorTimedOut: return "No answer"
        case NSURLErrorCannotConnectToHost: return "Refused"
        case NSURLErrorSecureConnectionFailed, NSURLErrorServerCertificateUntrusted: return "Not secure"
        case NSURLErrorNotConnectedToInternet: return "Not reached"
        case NSURLErrorNetworkConnectionLost: return "Cut off"
        default: return nil
        }
    }

    var body: some View {
        VStack(spacing: 28) {
            if let host {
                SiteMark(host: host, size: 56)
                    .opacity(0.6)
                    .overlay(alignment: .bottomTrailing) {
                        Image(systemName: signIn != nil ? "wifi.exclamationmark" : offline ? "wifi.slash"
                              : waiting ? "hourglass" : code == NSURLErrorTimedOut ? "clock" : "exclamationmark")
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(Palette.muted)
                            .frame(width: 28, height: 28)
                            .elevated(.lift, in: Circle())
                            .offset(x: 8, y: 8)
                    }
                    .accessibilityHidden(true)
            }
            VStack(spacing: 8) {
                Text(title)
                    .font(.system(size: 22, weight: .semibold))
                    .kerning(-0.3)
                    .foregroundStyle(Palette.ink)
                if let detail {
                    Text(detail)
                        .font(.system(size: 13))
                        .foregroundStyle(Palette.muted)
                }
                if waiting {
                    ProgressView()
                        .controlSize(.small)
                        .padding(.top, 6)
                        .accessibilityLabel("Waiting")
                }
            }
            .multilineTextAlignment(.center)
            if let host, let verdict { way(to: host, verdict) }
            HStack(spacing: 8) {
                if let signIn {
                    Pill("Open sign-in page", filled: true, large: true) { openSignIn(signIn) }
                    Pill("Try again", large: true, action: retry)
                } else if waiting {
                    // It loads by itself: trying now is the lesser way.
                    Pill("Try now", large: true, action: retry)
                } else {
                    Pill("Try again", filled: true, large: true, action: retry)
                }
                if signIn == nil, !waiting, let browser, let host, browser.searchURL(for: host) != nil {
                    Pill("Search the web for it", large: true) {
                        if let url = browser.searchURL(for: host) { tab?.web.open(url) }
                    }
                }
            }
            if let tab, let address = tab.shownURL, code != 0 {
                VStack(spacing: 10) {
                    Disclosure("Details", open: $detailed)
                    if detailed {
                        Text("\(address.absoluteString)\n\(message) (\(code))")
                            .font(.system(size: 12, design: .monospaced))
                            .foregroundStyle(Palette.muted)
                            .textSelection(.enabled)
                            .padding(.horizontal, 14)
                            .padding(.vertical, 12)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(Palette.hover, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    }
                }
            }
        }
        .frame(maxWidth: 460)
        .padding(.horizontal, 24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Palette.ground)
    }

    /// In a tab of its own beside this one; a small window, which has no
    /// tabs, goes there itself.
    private func openSignIn(_ page: URL) {
        guard let tab else { return }
        if let browser {
            browser.openWiFiSignIn(page, from: tab)
        } else {
            tab.forWiFiSignIn = true
            tab.web.open(page)
        }
    }

    /// The Mac, the network, the site: how far the page got.
    private func way(to host: String, _ verdict: String) -> some View {
        HStack(alignment: .top, spacing: 0) {
            stop(symbol: "laptopcomputer", "Your Mac", offline ? "Offline" : "Online", good: !offline)
            leg(whole: !offline)
            stop(symbol: "wifi", "Network", offline ? "Not connected" : signIn != nil ? "Wants a sign-in" : "Connected",
                 good: !offline && signIn == nil)
            leg(whole: false)
            VStack(spacing: 8) {
                SiteMark(host: host, size: 18)
                    .opacity(0.6)
                    .frame(width: 40, height: 40)
                    .elevated(.lift, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                Text(host).font(.system(size: 12)).foregroundStyle(Palette.ink).lineLimit(1).truncationMode(.middle)
                Text(verdict).font(.system(size: 12)).foregroundStyle(Palette.unsafe)
            }
            .frame(maxWidth: .infinity)
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 18)
        .background(Palette.hover, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .accessibilityElement(children: .combine)
    }

    private func stop(symbol: String, _ name: String, _ says: String, good: Bool) -> some View {
        VStack(spacing: 8) {
            Image(systemName: symbol)
                .font(.system(size: 14))
                .foregroundStyle(Palette.ink)
                .frame(width: 40, height: 40)
                .elevated(.lift, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            Text(name).font(.system(size: 12)).foregroundStyle(Palette.ink)
            Text(says).font(.system(size: 12)).foregroundStyle(good ? Palette.safe : Palette.unsafe)
        }
        .frame(maxWidth: .infinity)
    }

    private func leg(whole: Bool) -> some View {
        ZStack {
            if whole {
                Capsule().fill(Palette.ink).frame(height: 2)
            } else {
                Line().stroke(Palette.faint, style: StrokeStyle(lineWidth: 2, dash: [5, 4])).frame(height: 2)
                Image(systemName: "xmark")
                    .font(.system(size: 8, weight: .bold))
                    .foregroundStyle(Palette.unsafe)
                    .frame(width: 18, height: 18)
                    .elevated(.lift, in: Circle())
            }
        }
        .frame(width: 56, height: 40)
    }

    private struct Line: Shape {
        func path(in rect: CGRect) -> Path {
            Path { $0.move(to: CGPoint(x: rect.minX, y: rect.midY)); $0.addLine(to: CGPoint(x: rect.maxX, y: rect.midY)) }
        }
    }
}

/// Hands back the NSWindow once there is one. SwiftUI has no opinion about
/// traffic lights or title bars, and both need settling by hand here.
struct WindowSetup: NSViewRepresentable {
    let ready: (NSWindow) -> Void

    func makeNSView(context: Context) -> NSView { Probe(ready: ready) }
    func updateNSView(_ view: NSView, context: Context) {}

    private final class Probe: NSView {
        let ready: (NSWindow) -> Void

        init(ready: @escaping (NSWindow) -> Void) {
            self.ready = ready
            super.init(frame: .zero)
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) { fatalError() }

        /// Here only to learn the window, never to be clicked: set behind or
        /// over something that spans the whole window — Fold's layer does,
        /// since its band runs along the top — a view that answered would
        /// take every click meant for the page and the tabs.
        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            guard let window else { return }
            // The window is still being put together at this point; anything
            // set now gets overwritten a moment later. Only if the view is
            // still in it then: a window traded away again in the meantime
            // (Browsers.rehost) belongs to another browser's view by now.
            DispatchQueue.main.async { if self.window === window { self.ready(window) } }
        }
    }
}

/// Drag to move, double-click to fill the screen. Lifted from the canvas app —
/// with the title bar hidden the interface swallows the clicks a title bar
/// would have handled, and they have to be put back.
struct DragStrip: NSViewRepresentable {
    /// How much of the leading edge belongs to the tabs. A representable is a
    /// real view sitting under everything SwiftUI draws on top of it, and a
    /// real view takes the click first — so the run the tabs occupy is refused
    /// here and falls through to them.
    var reserved: CGFloat = 0
    /// How much of the top belongs to whatever is drawn there, measured from
    /// the top edge. The column of tabs uses this the way the strip uses the
    /// leading run.
    var below: CGFloat = 0
    /// The run at the trailing end that belongs to a button.
    var trailing: CGFloat = 0
    /// How tall the things in the reserved runs are, centred in the strip:
    /// above and below them the strip is title bar again, where a press
    /// moves the window and a double-click does what a title bar's does.
    /// Nil, the runs are theirs all the way up and down. The tabs are 28
    /// points in a 52-point strip, and the 12 above and below each were the
    /// one stretch of the top of the window nothing could take hold of.
    var band: CGFloat? = nil
    /// Stands in for the title bar's own double-click, in a strip that is
    /// empty tab-row rather than title bar: the empty space below or after
    /// the tabs, where a double-click opens a new tab instead of zooming the
    /// window.
    var onDoubleClick: (() -> Void)? = nil
    /// What a right-click on the strip brings up, if anything: the
    /// column's own menu (ColumnMenu), made when it is asked for.
    var menu: (() -> NSMenu?)? = nil
    /// The strip lies over a page (Fold's band along the top): what the page
    /// has to press there, a field, a button, a link, text, takes the press
    /// itself, and the strip moves the window only over the rest (idea 928).
    var overPage = false
    /// A right-click asked about by the bench (`columnmenu`), where there
    /// is no event: the strips answer the hit test as they would for one.
    @MainActor static var probingRightClick = false

    /// Whether the pointer at `point` (in the window's coordinates) is over
    /// something in the title bar a press would pick up rather than the
    /// window: what a press there would land on is neither a strip, which
    /// moves the window itself, nor the title bar's own (the lights).
    /// Below the title bar macOS never drags the window, so nothing there.
    @MainActor static func holdsWindow(at point: NSPoint, in window: NSWindow) -> Bool {
        guard !window.styleMask.contains(.fullScreen), let frame = window.contentView?.superview else { return false }
        let bar = window.standardWindowButton(.closeButton)?.superview?.superview
        let band = bar.map(\.frame.height) ?? (window.frame.height - window.contentLayoutRect.height)
        guard point.y >= window.frame.height - band else { return false }
        guard let hit = frame.hitTest(frame.convert(point, from: nil)) else { return false }
        if hit is Strip { return false }
        if let bar, hit.isDescendant(of: bar) { return false }
        return true
    }

    /// See Strip.hover: for the bench.
    @MainActor static func hover(_ window: NSWindow, at point: NSPoint) -> Bool { Strip.hover(window, at: point) }

    func makeNSView(context: Context) -> Strip { Strip() }

    func updateNSView(_ view: Strip, context: Context) {
        view.reserved = reserved
        view.below = below
        view.trailing = trailing
        view.band = band
        view.onDoubleClick = onDoubleClick
        view.rightMenu = menu
        view.overPage = overPage
    }

    final class Strip: NSView {
        var reserved: CGFloat = 0 { didSet { if reserved != oldValue { aimCursor() } } }
        var below: CGFloat = 0 { didSet { if below != oldValue { aimCursor() } } }
        var trailing: CGFloat = 0 { didSet { if trailing != oldValue { aimCursor() } } }
        var band: CGFloat? { didSet { if band != oldValue { aimCursor() } } }

        /// Whether `inside` (the strip's own, from the bottom) is in a
        /// reserved run's band: theirs, not the strip's.
        private func reservedAt(_ inside: NSPoint) -> Bool {
            guard inside.x < reserved || inside.x > bounds.width - trailing else { return false }
            guard let band else { return true }
            return abs(inside.y - bounds.height / 2) <= band / 2
        }
        var onDoubleClick: (() -> Void)?
        var rightMenu: (() -> NSMenu?)?
        var overPage = false { didSet { if !overPage { passing = [] } } }

        /// Where, in the window's coordinates, the page under the band has
        /// something of its own to press: the field, button, link or text the
        /// pointer was last over, as the page said (see PageUnder). The
        /// strip leaves those to the page. Amazon's search box lies flush
        /// with the top of its page, and a press-drag to select its text
        /// moved the window instead (idea 928); Arc selects the text.
        var passing: [NSRect] = [] { didSet { if passing != oldValue { aimCursor() } } }
        /// The point a question to the page is out for, and the one asked
        /// for while it was, to ask next: one at a time, however fast the
        /// pointer moves.
        private var asking = false
        private var askNext: NSPoint?
        /// The page `passing` belongs to, which the press is handed to.
        weak var page: WKWebView?

        private var pressed: NSEvent?
        private var moved = false
        private var over = false
        /// How many strips the pointer is over, per window: the strips
        /// overlap (the corner's lies in the row's).
        private static var hovered: [ObjectIdentifier: Int] = [:]

        /// The strip moves the window and answers the double-click itself.
        /// Left to say yes, AppKit takes drags on too in the title bar the
        /// strip sits in. Double-clicks are claimed with our own click
        /// recognizer below: since idea 744 kept the window movable over the
        /// strip, AppKit's title bar double-click recognizer on NSThemeFrame
        /// fired alongside mouseUp, zooming twice (back to where it started)
        /// or zooming the window when double-clicking empty tab space for a
        /// new tab.
        override var mouseDownCanMoveWindow: Bool { false }

        override init(frame frameRect: NSRect) {
            super.init(frame: frameRect)
            installDoubleClick()
        }

        required init?(coder: NSCoder) {
            super.init(coder: coder)
            installDoubleClick()
        }

        private func installDoubleClick() {
            let recognizer = NSClickGestureRecognizer(target: self, action: #selector(handleDoubleClick(_:)))
            recognizer.numberOfClicksRequired = 2
            recognizer.delaysPrimaryMouseButtonEvents = false
            addGestureRecognizer(recognizer)
        }

        override func hitTest(_ point: NSPoint) -> NSView? {
            let inside = convert(point, from: superview)
            guard !reservedAt(inside) else { return nil }
            if !passing.isEmpty, let page, let holder = page.superview, page.window === window, !page.isHiddenOrHasHiddenAncestor {
                let at = convert(inside, to: nil)
                // Handed to the page itself: let through, SwiftUI's window
                // answers for itself rather than for the page lying lower
                // than the band.
                if passing.contains(where: { $0.contains(at) }) { return page.hitTest(holder.convert(at, from: nil)) }
            }
            // A right-click over the rows, with a menu to give: the strip
            // lies behind them, so it is asked only where no row, heading
            // or button took it first — the gaps between them.
            let right = NSApp.currentEvent?.type == .rightMouseDown || DragStrip.probingRightClick
            // AppKit measures up from the bottom; the reservation is from the top.
            guard bounds.height - inside.y >= below || (right && rightMenu != nil) else { return nil }
            return super.hitTest(point)
        }

        override func menu(for event: NSEvent) -> NSMenu? {
            rightMenu?() ?? super.menu(for: event)
        }

        /// The window is not movable while the pointer is over something in
        /// the title bar a press would pick up — a tab, a button in the row:
        /// macOS starts a title bar's drag before the app sees the press, so
        /// a tab picked up in the row carried the window off unless the
        /// window was unmovable already (#668). Everywhere else it is
        /// movable, the strip's own empty run, the lights and everything
        /// under the title bar included, for Window › Move & Resize, tiling
        /// and window managers (#286). It was unmovable over the whole of
        /// every strip, the column of tabs included, and a window manager
        /// worked from the title bar — Swish's swipes are made there — found
        /// a window that said it couldn't be moved (idea 744).
        override func updateTrackingAreas() {
            super.updateTrackingAreas()
            for area in trackingAreas { removeTrackingArea(area) }
            addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .mouseMoved, .activeAlways, .inVisibleRect], owner: self))
        }

        override func mouseEntered(with event: NSEvent) { aim(event.locationInWindow) }
        override func mouseMoved(with event: NSEvent) { aim(event.locationInWindow) }
        override func mouseExited(with event: NSEvent) { hold(false); passing = []; aimed = nil }

        override func viewWillMove(toWindow newWindow: NSWindow?) {
            hold(false)
            super.viewWillMove(toWindow: newWindow)
        }

        private func aim(_ point: NSPoint) {
            guard let window else { return }
            if overPage { ask(point) }
            aimed = point
            hold(DragStrip.holdsWindow(at: point, in: window))
        }

        /// Where the pointer was last over the band: the page's answer comes
        /// after the move that asked for it, and the window is held or let
        /// go again by it there, for a press that comes before any next move.
        private var aimed: NSPoint?

        /// Asks the page under `point` (the window's) whether it has
        /// something to press there, and keeps the answer in `passing`.
        /// Asked as the pointer moves over the band, so the answer is there
        /// before the press; a page that has nothing there, or no page, and
        /// the band is title bar.
        private func ask(_ point: NSPoint) {
            guard !asking else { askNext = point; return }
            guard let window, PageUnder.web(in: window, at: point) != nil else { passing = []; page = nil; return }
            asking = true
            PageUnder.ask(in: window, at: point) { [weak self] web, rect in
                guard let self else { return }
                self.asking = false
                if let web, let rect {
                    self.page = web
                    self.passing = [rect]
                } else {
                    self.passing = []
                }
                if let aimed = self.aimed, let window = self.window, self.askNext == nil {
                    self.hold(DragStrip.holdsWindow(at: aimed, in: window))
                }
                if let next = self.askNext {
                    self.askNext = nil
                    self.ask(next)
                }
            }
        }

        private func hold(_ on: Bool) {
            guard let window, on != over else { return }
            over = on
            let id = ObjectIdentifier(window)
            let count = max(0, (Strip.hovered[id] ?? 0) + (on ? 1 : -1))
            Strip.hovered[id] = count == 0 ? nil : count
            window.isMovable = Strip.movable(window)
        }

        /// What AppKit itself said, in the last hover, of a single press
        /// there: that it would move the window (for the bench).
        static var titleDrag: Bool?

        /// AppKit's own word on whether a single press at `point` starts the
        /// window's drag, where it gives one (a private method: the bench
        /// only).
        static func appKitDrags(_ window: NSWindow, at point: NSPoint) -> Bool? {
            let sel = NSSelectorFromString("_shouldStartWindowDragForEvent:")
            guard window.responds(to: sel),
                  let press = NSEvent.mouseEvent(with: .leftMouseDown, location: point, modifierFlags: [],
                                                 timestamp: ProcessInfo.processInfo.systemUptime,
                                                 windowNumber: window.windowNumber, context: nil, eventNumber: 0,
                                                 clickCount: 1, pressure: 1)
            else { return nil }
            typealias Ask = @convention(c) (AnyObject, Selector, NSEvent) -> Bool
            return unsafeBitCast(window.method(for: sel), to: Ask.self)(window, sel, press)
        }

        /// Windows whose page has something to press under the pointer in
        /// AppKit's title bar, below every strip (see holdForPage).
        private static var pageHeld: Set<ObjectIdentifier> = []

        /// The page in a window's title bar: where the pointer is there (nil
        /// once it has left), whether a question to the page is out and for
        /// where, and the page's last answer, in the window's coordinates,
        /// and where it was asked for.
        private struct Zone {
            var at: NSPoint?
            var asking = false
            var asked: NSPoint?
            var box: NSRect?
            var answered: NSPoint?

            /// Held where the last answer says the page has something, and
            /// wherever the page has not answered yet: Amazon's page, busy,
            /// took longer than a moving pointer to answer (bench, hidden,
            /// over 0.4 s), and a press in that time is the page's rather
            /// than the window's. Let go only where the page said it has
            /// nothing.
            func holds(_ point: NSPoint) -> Bool {
                box?.contains(point) == true || answered != point
            }
        }
        private static var zones: [ObjectIdentifier: Zone] = [:]

        private static func setHeld(_ on: Bool, _ window: NSWindow) {
            let id = ObjectIdentifier(window)
            guard on != pageHeld.contains(id) else { return }
            if on { pageHeld.insert(id) } else { pageHeld.remove(id) }
            window.isMovable = movable(window)
        }

        /// Movable unless the pointer is over a strip's held part or over the
        /// page in the title bar.
        static func movable(_ window: NSWindow) -> Bool {
            let id = ObjectIdentifier(window)
            return hovered[id] == nil && !pageHeld.contains(id)
        }

        /// The page in the title bar. With the tabs in the column the page
        /// goes up to the window's top, and AppKit takes the top 32 points of
        /// a window with a see-through title bar as title bar: a single press
        /// anywhere there, on whatever view, starts the window's drag, before
        /// the view under it hears of the press, while the window is movable
        /// (NSWindow _shouldStartWindowDragForEvent:: movable, see-through,
        /// not full screen, in the title bar's frame). Amazon's search box
        /// starts 11 points down its page, under the band (Fold.top, 12
        /// points), and most of it lay in those 32: a press-drag to select its
        /// text moved the window though the band handed its own part to the
        /// page (idea 935). So, as for a tab in the row (#668), the window is
        /// unmovable while the pointer is over what the page has to press
        /// there, asked of the page as the band asks it (PageUnder), at each
        /// move the page hears (PointerGate), and until the page has
        /// answered (Zone.holds). The last answer holds the window at once
        /// while the pointer stays over the same thing; over empty page,
        /// once the page has said so, the window is movable, for window
        /// managers (idea 744), as over the band.
        static func holdForPage(_ page: NSView, at point: NSPoint) {
            guard let window = page.window else { return }
            let id = ObjectIdentifier(window)
            var inside = false
            if point.y >= window.contentLayoutRect.maxY, !window.styleMask.contains(.fullScreen),
               let frame = window.contentView?.superview,
               let hit = frame.hitTest(frame.convert(point, from: nil)) {
                inside = hit === page || hit.isDescendant(of: page)
            }
            var zone = zones[id] ?? Zone()
            guard inside else {
                if zone.at != nil { zone.at = nil; zones[id] = zone }
                setHeld(false, window)
                return
            }
            zone.at = point
            zones[id] = zone
            setHeld(zone.holds(point), window)
            askZone(window)
        }

        /// Asks the page about where the pointer is in its title bar, one
        /// question at a time, and holds or lets go the window by the answer.
        private static func askZone(_ window: NSWindow) {
            let id = ObjectIdentifier(window)
            guard var zone = zones[id], !zone.asking, let at = zone.at else { return }
            zone.asking = true
            zone.asked = at
            zones[id] = zone
            PageUnder.ask(in: window, at: at) { [weak window] _, box in
                guard var zone = zones[id] else { return }
                zone.asking = false
                zone.box = box
                zone.answered = zone.asked
                zones[id] = zone
                guard let window else { zones[id] = nil; return }
                guard let now = zone.at else { return }
                setHeld(zone.holds(now), window)
                if now != zone.asked { askZone(window) }
            }
        }

        /// The pointer has left the page: nothing of it holds the window.
        static func releaseForPage(_ window: NSWindow?) {
            guard let window else { return }
            let id = ObjectIdentifier(window)
            zones[id]?.at = nil
            setHeld(false, window)
        }

        /// The bench's hover (`hit … hover`): the pointer put at `point` over
        /// every strip under it, whether the window is movable then, and the
        /// pointer taken away again. A hidden probe's window has no pointer.
        static func hover(_ window: NSWindow, at point: NSPoint) -> Bool {
            var under: [Strip] = []
            func walk(_ view: NSView) {
                if let strip = view as? Strip, !strip.isHiddenOrHasHiddenAncestor,
                   strip.bounds.contains(strip.convert(point, from: nil)) { under.append(strip) }
                for sub in view.subviews { walk(sub) }
            }
            var pages: [NSView] = []
            func pagesUnder(_ view: NSView) {
                if view is PageView, !view.isHiddenOrHasHiddenAncestor,
                   view.bounds.contains(view.convert(point, from: nil)) { pages.append(view) }
                for sub in view.subviews { pagesUnder(sub) }
            }
            if let frame = window.contentView?.superview { walk(frame); pagesUnder(frame) }
            for strip in under { strip.aim(point) }
            for page in pages { holdForPage(page, at: point) }
            let movable = window.isMovable
            titleDrag = appKitDrags(window, at: point)
            for strip in under { strip.hold(false); strip.aimed = nil }
            releaseForPage(window)
            return movable
        }

        /// A title bar's pointer is the arrow. The strip had no say in it,
        /// so the I-beam a page or a field last set came along onto the
        /// title bar and stayed through the whole drag of the window (#1094).
        /// Only over the run the strip takes clicks in (see hitTest).
        override func resetCursorRects() {
            let room = NSRect(x: reserved, y: 0,
                              width: max(0, bounds.width - trailing - reserved),
                              height: max(0, bounds.height - below))
            // Not over what the page takes (see passing): its own pointer there.
            var runs = [room]
            for pass in passing.map({ convert($0, from: nil) }) {
                runs = runs.flatMap { run -> [NSRect] in
                    guard run.intersects(pass) else { return [run] }
                    return [NSRect(x: run.minX, y: run.minY, width: max(0, pass.minX - run.minX), height: run.height),
                            NSRect(x: pass.maxX, y: run.minY, width: max(0, run.maxX - pass.maxX), height: run.height)]
                }
            }
            for run in runs where run.width > 0 && run.height > 0 { addCursorRect(run, cursor: .arrow) }
            // Above and below the reserved runs' band, the whole width.
            guard let band, below == 0 else { return }
            let edge = max(0, (bounds.height - band) / 2)
            guard edge > 0 else { return }
            addCursorRect(NSRect(x: 0, y: 0, width: bounds.width, height: edge), cursor: .arrow)
            addCursorRect(NSRect(x: 0, y: bounds.height - edge, width: bounds.width, height: edge), cursor: .arrow)
        }

        private func aimCursor() { window?.invalidateCursorRects(for: self) }

        override func mouseDown(with event: NSEvent) {
            pressed = event
            moved = false
            NSCursor.arrow.set()
        }

        /// Here the window is let go for the one drag, handed to the system's
        /// own window drag so it snaps and tiles as any window does.
        override func mouseDragged(with event: NSEvent) {
            guard let window, let pressed, !moved else { return }
            let dx = event.locationInWindow.x - pressed.locationInWindow.x
            let dy = event.locationInWindow.y - pressed.locationInWindow.y
            // A little slack, so a shaky click is still a click.
            if abs(dx) < 3 && abs(dy) < 3 { return }
            moved = true
            window.isMovable = true
            window.performDrag(with: pressed)
            window.isMovable = Strip.movable(window)
        }

        /// A double-click does what a title bar's does, unless this strip
        /// stands for empty tab row instead, in which case it opens a new
        /// tab, the same as the button it is standing in for. Claimed via
        /// NSClickGestureRecognizer rather than mouseUp so AppKit's own
        /// NSThemeFrame title bar recognizer does not fire on the same click
        /// while the window stays movable for window managers (idea 744).
        @objc private func handleDoubleClick(_ recognizer: NSClickGestureRecognizer) {
            guard !moved else { return }
            performDoubleClick(at: recognizer.location(in: self))
        }

        /// Runs the strip's double-click action at a point in the strip's own
        /// coordinates. Also called by `bench hit … double` on a hidden probe.
        func performDoubleClick(at inside: NSPoint) {
            guard let window else { return }
            // Above or below the tabs is title bar, not empty tab row.
            if let onDoubleClick, inside.x >= reserved, inside.x <= bounds.width - trailing {
                onDoubleClick()
                return
            }
            // System Settings › Desktop & Dock: what double-clicking a title
            // bar should do. Unset means the default, which fills the screen.
            switch UserDefaults.standard.string(forKey: "AppleActionOnDoubleClick") {
            case "Minimize": window.miniaturize(nil)
            case "None": break
            default: window.zoom(nil)
            }
        }
    }
}


/// Something in the title bar that is a button and title bar both: the
/// address above the page (#396). Let go where it went down, a press is a
/// click and does `act`; carried off, it moves the window, as Arc's address
/// does, handed to the system's own drag as the strip's is. A real view laid
/// over it, as CloseClick is, and asked first, that answers only a left
/// press: the pointer moving (the line's hover), a right-click and a
/// ⌃-click (its menu) go through to what is under it. The window is held
/// still over it (DragStrip.holdsWindow), so the press is this view's
/// before AppKit can take it for the title bar's.
struct DragOrClick: NSViewRepresentable {
    var armed = true
    let act: () -> Void

    func makeNSView(context: Context) -> Grip { Grip() }

    func updateNSView(_ view: Grip, context: Context) {
        view.armed = armed
        view.act = act
    }

    /// Whether a press that went down at `start` and is at `now` has been
    /// carried off: the strip's slack, so a shaky click is still a click.
    static func carried(from start: NSPoint, to now: NSPoint) -> Bool {
        abs(now.x - start.x) >= 3 || abs(now.y - start.y) >= 3
    }

    /// Whether it takes this event: a left press, not a ⌃-click.
    static func takes(_ event: NSEvent?) -> Bool {
        guard let event else { return false }
        return event.type == .leftMouseDown && !event.modifierFlags.contains(.control)
    }

    final class Grip: NSView {
        var armed = true
        var act: () -> Void = {}
        private var pressed: NSEvent?
        private var moved = false

        /// AppKit's title bar drag would start before the press is heard.
        override var mouseDownCanMoveWindow: Bool { false }

        /// Asked about every event over it, the pointer moving included.
        override func hitTest(_ point: NSPoint) -> NSView? {
            guard armed, DragOrClick.takes(NSApp.currentEvent) else { return nil }
            return super.hitTest(point)
        }

        override func mouseDown(with event: NSEvent) {
            pressed = event
            moved = false
        }

        override func mouseDragged(with event: NSEvent) {
            guard let window, let pressed, !moved,
                  DragOrClick.carried(from: pressed.locationInWindow, to: event.locationInWindow)
            else { return }
            moved = true
            window.isMovable = true
            window.performDrag(with: pressed)
            window.isMovable = DragStrip.Strip.movable(window)
        }

        /// The system's drag keeps the release to itself; a click is let go
        /// over the line, as a button's is.
        override func mouseUp(with event: NSEvent) {
            guard pressed != nil else { return }
            pressed = nil
            if !moved, bounds.contains(convert(event.locationInWindow, from: nil)) { act() }
        }
    }
}

/// What a page has under a point of the band along the top of the window
/// (see DragStrip.overPage): whether a press there is the page's.
enum PageUnder {
    /// The page shown under `point` (the window's), the topmost where
    /// pages lie over each other. Looked for among the window's views: a
    /// hit test through the band ends at SwiftUI's own view, which answers
    /// for everything drawn in it rather than for a page lying lower.
    @MainActor static func web(in window: NSWindow, at point: NSPoint) -> WKWebView? {
        guard let root = window.contentView?.superview ?? window.contentView else { return nil }
        var found: WKWebView?
        func walk(_ view: NSView) {
            guard !view.isHidden, view.alphaValue > 0.01 else { return }
            if let web = view as? WKWebView {
                if web.convert(web.bounds, to: nil).contains(point) { found = web }
                return
            }
            for sub in view.subviews { walk(sub) }
        }
        walk(root)
        return found
    }

    /// Asks the page under `point` (the window's) what a press there is
    /// for, and hands back that page and the box of it, in the window's
    /// coordinates, or nil where the page has nothing (or there is no page).
    @MainActor static func ask(in window: NSWindow, at point: NSPoint,
                               _ done: @escaping @MainActor (WKWebView?, NSRect?) -> Void) {
        guard let web = web(in: window, at: point) else { done(nil, nil); return }
        let scale = max(0.01, web.magnification * web.pageZoom)
        let at = web.convert(point, from: nil)
        web.evaluateJavaScript(script(x: at.x / scale, y: at.y / scale), in: nil, in: Web.world) { [weak web] result in
            MainActor.assumeIsolated {
                guard let web, let box = try? result.get() as? [Double], box.count == 4 else { done(nil, nil); return }
                let rect = NSRect(x: box[0] * scale, y: box[1] * scale,
                                  width: max(0, box[2] - box[0]) * scale, height: max(0, box[3] - box[1]) * scale)
                done(web, web.convert(rect, to: nil))
            }
        }
    }

    /// The page's own answer, in its isolated world: the box, in CSS pixels
    /// of the viewport, of what at (x, y) a press is for — a field, a button,
    /// a link, something marked as one or with a hand for a pointer, a frame
    /// or a player, text that can be selected — or null for empty page,
    /// where the band may move the window.
    static func script(x: CGFloat, y: CGFloat) -> String {
        """
        (function (x, y) {
          var el = document.elementFromPoint(x, y);
          while (el && el.shadowRoot) {
            var deeper = el.shadowRoot.elementFromPoint(x, y);
            if (!deeper || deeper === el) break;
            el = deeper;
          }
          if (!el || el === document.documentElement || el === document.body) el = null;
          function box(e) { var r = e.getBoundingClientRect(); return [r.left, r.top, r.right, r.bottom]; }
          var takes = 'input,textarea,select,button,a[href],label,summary,iframe,embed,object,video,audio,canvas,' +
            '[contenteditable]:not([contenteditable="false"]),[role="button"],[role="link"],[role="textbox"],' +
            '[role="searchbox"],[role="combobox"],[role="tab"],[role="menuitem"],[role="checkbox"],[role="switch"],' +
            '[role="slider"],[draggable="true"],[onclick]';
          if (el) {
            var hit = el.closest(takes);
            if (hit) return box(hit);
            if (el.isContentEditable) return box(el);
            for (var e = el; e && e !== document.body; e = e.parentElement) {
              var c = getComputedStyle(e).cursor;
              if (c && c !== 'auto' && c !== 'default') return box(e);
            }
          }
          // Text: the character under the point, where it can be selected.
          var caret = document.caretRangeFromPoint ? document.caretRangeFromPoint(x, y) : null;
          var node = caret && caret.startContainer;
          if (node && node.nodeType === 3 && /\\S/.test(node.data)) {
            var holder = node.parentElement;
            if (holder && getComputedStyle(holder).userSelect !== 'none' && getComputedStyle(holder).webkitUserSelect !== 'none') {
              var span = document.createRange();
              span.selectNodeContents(node);
              var rects = span.getClientRects();
              for (var i = 0; i < rects.length; i++) {
                var r = rects[i];
                if (x >= r.left - 1 && x <= r.right + 1 && y >= r.top - 1 && y <= r.bottom + 1) return [r.left, r.top, r.right, r.bottom];
              }
            }
          }
          return null;
        })(\(x), \(y))
        """
    }
}

/// The three buttons as they look when the app is not the one you are using.
///
/// macOS does draw its own in that state, but in a light window they come out
/// nearly white on white — Apple's own choice, and the reason a pale window
/// looks like it has lost its controls while a dark one does not. So the
/// system's are put away and these are drawn in exactly their place, read from
/// the real buttons rather than guessed at.
///
/// It lives inside the title bar rather than in the window's content, because
/// the title bar draws above everything the app puts on screen.
final class RestingLights: NSView {
    /// Set again each time the title bar is laid out — every change of
    /// screen, key window or size — and redrawn only when they moved.
    var spots: [CGRect] = [] {
        didSet {
            guard spots != oldValue else { return }
            needsDisplay = true
            updateTrackingAreas()
        }
    }

    private var tracking: NSTrackingArea?

    /// The pointer over the buttons: macOS lights them up, colours and
    /// signs, even with the app in the background, and these drawn on top
    /// left grey circles over them, half covering what macOS drew (Search #1838,
    /// seen on Sequoia in every layout). They step aside while it is there.
    ///
    /// Where the pointer is comes from the screen's own reading, current
    /// whichever app is in front, and from the enter and exit the tracking
    /// area hands over: the window's own reading is the last event the app
    /// had, which with the app behind can be from before the pointer came,
    /// and the circles stayed over the lit buttons on Sequoia (Search
    /// #2484).
    override func draw(_ dirty: NSRect) {
        if !RestingLights.under {
            let pointer = window.map { convert($0.convertPoint(fromScreen: NSEvent.mouseLocation), from: nil) }
            guard !over, RestingLights.drawn(spots: spots, pointer: pointer) else { return }
        }
        Palette.NS.resting.setFill()
        for spot in spots { NSBezierPath(ovalIn: RestingLights.disc(in: spot)).fill() }
    }

    /// On Sequoia macOS draws its own buttons over these, lit or not (both
    /// of Search's recordings, #1838 and #2484, show it), and lights them from further
    /// off than their frames. Stepping aside there only bared the buttons'
    /// own faint grey before they lit, and staying showed around them: these
    /// stay, no larger than the buttons, and what macOS lights covers them.
    private static let under: Bool = {
        if #available(macOS 26, *) { return false }
        if #available(macOS 15, *) { return true }
        return false
    }()

    /// The circle macOS draws in a button's frame. Before macOS 26 the frame
    /// is 14 by 16 and the circle 12 across in its middle: filled whole, it
    /// came out an oval, a grey ring around the lit button (Search #2800).
    static func disc(in spot: CGRect) -> CGRect {
        guard spot.height > spot.width else { return spot }
        let across = spot.width - 2
        return CGRect(x: spot.midX - across / 2, y: spot.midY - across / 2, width: across, height: across)
    }

    /// Whether the circles are drawn with the pointer at `pointer`: not
    /// while it is over the buttons, the gaps between them included, as
    /// macOS lights all three at once.
    static func drawn(spots: [CGRect], pointer: NSPoint?) -> Bool {
        guard let pointer, let group = RestingLights.group(spots) else { return true }
        return !group.contains(pointer)
    }

    /// The three buttons and the gaps between them, which macOS lights as one.
    private static func group(_ spots: [CGRect]) -> CGRect? {
        guard let first = spots.first else { return nil }
        return spots.dropFirst().reduce(first) { $0.union($1) }.insetBy(dx: -2, dy: -2)
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let tracking { removeTrackingArea(tracking) }
        tracking = nil
        // A new area hands over its own enter; until then, the screen's reading.
        over = false
        guard let group = RestingLights.group(spots) else { return }
        let area = NSTrackingArea(rect: group, options: [.mouseEnteredAndExited, .activeAlways], owner: self)
        addTrackingArea(area)
        tracking = area
    }

    /// The pointer inside the buttons' group, as the tracking area said.
    private(set) var over = false {
        didSet { if over != oldValue { needsDisplay = true } }
    }
    /// Back with the app behind again: an exit missed while hidden is no
    /// reason to leave the buttons bare.
    override func viewDidUnhide() {
        super.viewDidUnhide()
        over = false
    }
    override func mouseEntered(with event: NSEvent) { over = true; needsDisplay = true }
    override func mouseExited(with event: NSEvent) { over = false; needsDisplay = true }

    /// Never in the way of a click: the real buttons are underneath, and they
    /// come back the moment the app does.
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}
