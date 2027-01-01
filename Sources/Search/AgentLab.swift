import AppKit
import Combine
import SwiftUI
import WebKit

// Watching a coding agent's page (AgentLab, below): in the stage of your
// own window, in the page's place, until you go back to a tab of yours.

/// The page's size on the stage: as it is if it fits, smaller if not.
enum LabFit {
    /// From the stage's edge to the frame round the page.
    static let padding: CGFloat = 32
    /// The frame round the page.
    static let bezel: CGFloat = 10
    /// Under the frame, for the page's size.
    static let caption: CGFloat = 28

    /// 1 for a page that fits, less for one that doesn't; never more.
    static func scale(_ viewport: CGSize, in stage: CGSize) -> CGFloat {
        guard viewport.width > 0, viewport.height > 0 else { return 1 }
        let room = CGSize(width: stage.width - 2 * (padding + bezel),
                          height: stage.height - 2 * (padding + bezel) - caption)
        guard room.width > 1, room.height > 1 else { return 0.01 }
        return min(1, room.width / viewport.width, room.height / viewport.height)
    }

    /// "390×844", "393×852 · iPhone", and "2560×1440 · 1440p · 71%" for
    /// one shown smaller. Rounded down, so a page a little too big never
    /// says 100%.
    static func caption(_ viewport: CGSize, scale: CGFloat, device: String? = nil) -> String {
        let size = "\(Int(viewport.width))×\(Int(viewport.height))" + (device.map { " · \($0)" } ?? "")
        guard scale < 1 else { return size }
        return "\(size) · \(max(1, Int((scale * 100).rounded(.down))))%"
    }

    /// Where the page goes on the stage: whole points, so it stays sharp.
    static func shown(_ viewport: CGSize, scale: CGFloat) -> CGSize {
        CGSize(width: max(1, (viewport.width * scale).rounded(.down)), height: max(1, (viewport.height * scale).rounded(.down)))
    }
}

// MARK: - the stage

/// The page on a dark, dotted stage, in a frame like the device it is
/// the size of, with its size under it. A page too big for the stage is
/// drawn smaller by its holder's bounds: the holder's bounds are the
/// page's own size and its frame the size shown, so the page is still
/// laid out at its own width, pictures of it are still full size, and a
/// point in it (a click of yours, or one the agent hands the view) still
/// converts to the page's own coordinates. Once it is yours to use, a page
/// the size of a window fills the stage as a tab of yours does, laid out at
/// the stage's size, and goes back to its own before the agent has it again.
final class LabStage: NSView {
    let bezel = NSView()
    /// The page's corners clipped, unscaled.
    let screen = NSView()
    let holder = NSView()
    let cover = AgentWatch.Cover()
    let captionPill = NSView()
    let caption = NSTextField(labelWithString: "")
    let empty = NSTextField(labelWithString: "The page an agent works in shows here.")
    /// The agent's marks, over everything and in the way of nothing.
    var marks: NSView? {
        didSet {
            oldValue?.removeFromSuperview()
            if let marks { addSubview(marks) }
        }
    }
    /// The page's size, its scale, and where it is drawn from the stage's
    /// top left, each time the stage is laid out.
    var laidOut: (CGSize, CGFloat, CGRect) -> Void = { _, _, _ in }
    private(set) weak var web: WKWebView?
    private var watching: NSObjectProtocol?
    private var drawnSize = CGSize.zero
    /// Lun's accounts under a sign-in box of the page, over it in the
    /// holder, so they are placed from the page's top-left and scaled with
    /// it. Only ever drawn while you have a live page taken over
    /// (AgentRules.offersLogins); CardsOverPage draws nothing otherwise.
    private var cards: CardsHost?
    /// The page is yours to use: taken over, or no agent's any more.
    var yours = false {
        didSet {
            guard yours != oldValue else { return }
            // At once, not at the next layout: the agent may act before it.
            if !yours { restore() }
            needsLayout = true
        }
    }
    /// The size its agent has it at, while it fills the stage.
    private var own: CGSize?

    /// The page back at its agent's size, if it filled the stage.
    func restore() {
        guard let own else { return }
        self.own = nil
        if holds { web?.setFrameSize(own) }
    }

    /// Takes a click only on what it draws: the rest is the page's.
    final class CardsHost: NSHostingView<CardsOverPage> {
        override func hitTest(_ point: NSPoint) -> NSView? {
            let hit = super.hitTest(point)
            return hit === self ? nil : hit
        }
    }

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layerContentsRedrawPolicy = .onSetNeedsDisplay
        bezel.wantsLayer = true
        bezel.layer?.backgroundColor = Palette.NS.stageShell.cgColor
        bezel.layer?.borderColor = Palette.NS.stageRing.cgColor
        bezel.layer?.borderWidth = 1
        bezel.layer?.cornerCurve = .continuous
        screen.wantsLayer = true
        screen.layer?.backgroundColor = NSColor.white.cgColor
        screen.layer?.cornerRadius = Radius.control
        screen.layer?.cornerCurve = .continuous
        screen.layer?.masksToBounds = true
        screen.addSubview(holder)
        captionPill.wantsLayer = true
        captionPill.layer?.backgroundColor = Palette.NS.stageFill.cgColor
        captionPill.addSubview(caption)
        addSubview(bezel)
        addSubview(screen)
        addSubview(cover)
        addSubview(captionPill)
        addSubview(empty)
        caption.font = .monospacedDigitSystemFont(ofSize: 12, weight: .regular)
        empty.font = .systemFont(ofSize: 13)
        for label in [caption, empty] {
            label.textColor = Palette.NS.stageInk
            label.alignment = .center
        }
        show(nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    override var mouseDownCanMoveWindow: Bool { false }

    /// The stage, a little lighter in its middle, dotted every 22 points.
    override func draw(_ dirtyRect: NSRect) {
        Palette.NS.stage.setFill()
        dirtyRect.fill()
        NSGradient(starting: Palette.NS.stageGlow, ending: Palette.NS.stage)?
            .draw(in: bounds.insetBy(dx: -bounds.width * 0.2, dy: -bounds.height * 0.2), relativeCenterPosition: NSPoint(x: 0, y: 0.15))
        let dots = NSBezierPath()
        let step: CGFloat = 22
        var y = (dirtyRect.minY / step).rounded(.down) * step + step / 2
        while y < dirtyRect.maxY {
            var x = (dirtyRect.minX / step).rounded(.down) * step + step / 2
            while x < dirtyRect.maxX {
                dots.appendOval(in: NSRect(x: x - 0.75, y: y - 0.75, width: 1.5, height: 1.5))
                x += step
            }
            y += step
        }
        Palette.NS.stageDot.setFill()
        dots.fill()
    }

    /// The page on the stage, or none.
    func show(_ web: WKWebView?) {
        if let watching { NotificationCenter.default.removeObserver(watching) }
        watching = nil
        restore()
        self.web = web
        if let web {
            web.removeFromSuperview()
            web.autoresizingMask = []
            web.setFrameOrigin(.zero)
            holder.addSubview(web)
            if let cards { holder.addSubview(cards, positioned: .above, relativeTo: web) }
            // emulate, a full-page picture and an audit resize the page
            // while it is here: the stage follows.
            web.postsFrameChangedNotifications = true
            watching = NotificationCenter.default.addObserver(forName: NSView.frameDidChangeNotification, object: web, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.needsLayout = true }
            }
        }
        needsLayout = true
    }

    /// The accounts `browser` hangs from a box of `tab`'s page, over it;
    /// none without a browser.
    func showCards(of browser: Browser?, for tab: Tab.ID?) {
        guard let browser, let tab else {
            cards?.removeFromSuperview()
            cards = nil
            return
        }
        let view = CardsOverPage(browser: browser, tab: tab)
        if let cards {
            cards.rootView = view
        } else {
            let host = CardsHost(rootView: view)
            host.sizingOptions = []
            cards = host
            if let web, web.superview === holder {
                holder.addSubview(host, positioned: .above, relativeTo: web)
            } else {
                holder.addSubview(host)
            }
        }
        needsLayout = true
    }

    /// Whether the page is still here: the stage of your window takes a
    /// live tab you pick while it is shown.
    var holds: Bool { web.map { $0.superview === holder } ?? false }

    override func layout() {
        super.layout()
        if drawnSize != bounds.size {
            drawnSize = bounds.size
            needsDisplay = true
        }
        marks?.frame = bounds
        let here = holds
        for view in [bezel, screen, captionPill] { view.isHidden = !here }
        empty.isHidden = here
        empty.sizeToFit()
        empty.frame.origin = NSPoint(x: ((bounds.width - empty.frame.width) / 2).rounded(), y: ((bounds.height - empty.frame.height) / 2).rounded())
        guard here, let web else {
            cover.frame = .zero
            laidOut(.zero, 1, .zero)
            return
        }
        if yours, own != nil || LabDevices.kind(web.frame.size) == .desktop, bounds.width >= 1, bounds.height >= 1 {
            if own == nil { own = web.frame.size }
            if web.frame.size != bounds.size { web.setFrameSize(bounds.size) }
            for view in [bezel, captionPill] { view.isHidden = true }
            screen.frame = bounds
            screen.layer?.cornerRadius = 0
            holder.frame = screen.bounds
            holder.bounds = NSRect(origin: .zero, size: bounds.size)
            web.setFrameOrigin(.zero)
            cards?.frame = holder.bounds
            cover.frame = screen.frame
            laidOut(bounds.size, 1, bounds)
            return
        }
        let viewport = web.frame.size
        let scale = LabFit.scale(viewport, in: bounds.size)
        let size = LabFit.shown(viewport, scale: scale)
        let look = LabDevices.frame(viewport, scale: scale)
        caption.stringValue = LabFit.caption(viewport, scale: scale, device: LabDevices.name(for: viewport))
        caption.sizeToFit()
        // The frame and its caption together in the middle of the stage.
        let tall = size.height + 2 * LabFit.bezel + LabFit.caption
        let left = ((bounds.width - size.width) / 2).rounded()
        let bottom = ((bounds.height - tall) / 2).rounded() + LabFit.caption + LabFit.bezel
        screen.frame = NSRect(x: left, y: bottom, width: size.width, height: size.height)
        screen.layer?.cornerRadius = look.corner
        bezel.frame = screen.frame.insetBy(dx: -look.border, dy: -look.border)
        bezel.layer?.cornerRadius = look.corner + look.border
        holder.frame = screen.bounds
        holder.bounds = NSRect(origin: .zero, size: viewport)
        web.setFrameOrigin(.zero)
        cards?.frame = NSRect(origin: .zero, size: viewport)
        cover.frame = screen.frame
        let pill = NSSize(width: caption.frame.width + 16, height: caption.frame.height + 6)
        captionPill.frame = NSRect(x: ((bounds.width - pill.width) / 2).rounded(),
                                   y: bezel.frame.minY - 10 - pill.height, width: pill.width, height: pill.height)
        captionPill.layer?.cornerRadius = pill.height / 2
        caption.frame.origin = NSPoint(x: 8, y: 3)
        laidOut(viewport, scale, LabGeometry.fromTop(screen.frame, height: bounds.height))
    }
}

/// What shows in your window's stage while you watch an agent's page:
/// one bar over the page (the agent, what it is doing or asks, its steps,
/// Take Over or Hand Back, Stop, and back to your tab), and the stage under
/// it, drawn dark whatever the Mac's appearance, so the page is never taken
/// for one of yours; and over the page, what its agent asks before it
/// submits, beside the button it would press.
final class LabView: NSView {
    static let barHeight: CGFloat = 40

    let model = LabModel()
    let stage = LabStage(frame: NSRect(x: 0, y: 0, width: 800, height: 600))
    let bar: LabHost<AgentWatchBar>
    let marks: LabHost<LabMarksView>
    let ask: LabHost<LabAskView>

    override init(frame: NSRect) {
        bar = LabHost(rootView: AgentWatchBar(model: model))
        marks = LabHost(rootView: LabMarksView(model: model))
        ask = LabHost(rootView: LabAskView(model: model))
        super.init(frame: frame)
        wantsLayer = true
        stage.appearance = NSAppearance(named: .darkAqua)
        marks.appearance = NSAppearance(named: .darkAqua)
        marks.passesClicks = true
        // At the top of the window, as with the sidebar on, the bar was given
        // the title bar's inset: its words sat squeezed against its foot, and
        // it stopped short of the page.
        bar.safeAreaRegions = []
        marks.safeAreaRegions = []
        ask.safeAreaRegions = []
        // Only its card takes a click; the rest is the page's.
        ask.takes = { [model] in model.card }
        stage.marks = marks
        stage.laidOut = { [weak self] viewport, scale, screen in
            guard let model = self?.model else { return }
            // After layout, not in it: what the marks and the bar draw
            // follows on the next pass.
            DispatchQueue.main.async {
                model.set(\.viewport, viewport)
                model.set(\.scale, scale)
                model.set(\.screen, screen)
            }
        }
        for view in [stage, ask, bar] as [NSView] { addSubview(view) }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    override func layout() {
        super.layout()
        let width = bounds.width
        bar.frame = NSRect(x: 0, y: bounds.height - Self.barHeight, width: width, height: Self.barHeight)
        stage.frame = NSRect(x: 0, y: 0, width: width, height: max(0, bounds.height - Self.barHeight))
        ask.frame = stage.frame
    }

    /// What the bar and the cover say for the page shown.
    func say(client: String?, ask: String?, held: Bool, hasPage: Bool) {
        stage.cover.isHidden = held || !hasPage
        model.set(\.client, client)
        model.set(\.ask, hasPage ? ask : nil)
        model.set(\.held, hasPage && held)
        model.set(\.hasPage, hasPage)
    }
}

/// Watching an agent's page in your own window (#1171): picked on its card,
/// its icon or its pill, or from its notification, the page is moved in
/// from the room off every screen (PageRoom.headless) into the stage of the
/// window it works in, and back again at its size once you go back to a
/// tab of yours. Laid out at the agent's size all along, and drawn smaller
/// to fit: watching never resizes what the agent sees. Covered while it is
/// only watched (AgentWatch.Cover), so nothing you do reaches it until you
/// press Take Over; it is never shown for you, and it never takes your focus.
/// Yours, it fills the stage (LabStage.yours) until you hand it back.
@MainActor
final class AgentLab: NSObject, ObservableObject {
    static let shared = AgentLab()

    private var view: LabView?
    /// What the stage shows, once it has been made.
    var model: LabModel? { view?.model }
    /// The window whose stage shows an agent's page now, if one does.
    @Published private(set) var shownIn: ObjectIdentifier? {
        didSet { if shownIn == nil { shownBrowser = nil } }
    }
    /// That window's browser, told so for its rows (Browser.watchingAgent).
    private weak var shownBrowser: Browser? {
        didSet {
            guard oldValue !== shownBrowser else { return }
            oldValue?.watchingAgent = false
            shownBrowser?.watchingAgent = true
        }
    }
    /// The tab whose page is on the stage, and whose agent.
    private(set) weak var hosted: Tab? {
        didSet { if oldValue !== hosted { objectWillChange.send() } }
    }
    private var client: String?
    /// Whether the page shown is a headless one, put back at its size, or a
    /// live tab of yours, put back at the room's.
    private var hostedHeadless = true
    /// A tab you picked: shown until you pick another, even while the agent
    /// works in another of its tabs.
    private var picked: Tab.ID?
    /// What the bar follows of the tab shown and its agent.
    private var following: [AnyCancellable] = []
    private var loading: NSKeyValueObservation?
    private var refreshing = false
    /// The step whose keys the bubble shows.
    private var keysOf: Int?
    private var clicks: Any?

    /// Watching in a window now.
    var isOpen: Bool { shownIn != nil }

    /// The view the window's stage puts in the page's place while you watch.
    func stageView() -> LabView { made() }

    /// The colour of the space it is watched in, for the bar and the marks.
    func wear(_ tint: Color?) { view?.model.set(\.tint, tint) }

    /// Whether a page is on the stage of your window: it is counted as seen
    /// there, as in the room, so it never slows for being watched in a
    /// window that is covered (PageView.viewDidMoveToWindow).
    func stages(_ web: WKWebView) -> Bool {
        guard let view else { return false }
        return web.superview === view.stage.holder
    }

    // MARK: watching and leaving

    /// An agent's page, picked: in `browser`'s stage, in place of the tab you
    /// were on, which stays where it is.
    func watch(_ tab: Tab, client: String, in browser: Browser) {
        // Signed in as you are in a space, it is looked at there.
        if tab.asYou, let space = tab.agentSpace, space != browser.spaceID, browser.agentSpaces.contains(where: { $0.id == space }) {
            browser.switchSpace(to: space)
        }
        let id = ObjectIdentifier(browser)
        if shownIn != id {
            leave()
            shownIn = id
            shownBrowser = browser
        }
        host(tab, client: client, byYou: true)
        // Nothing of yours takes the keys meanwhile, and nor does the page
        // until you take it over.
        if let window = browser.window, !AgentWatch.shared.held(tab.id) { window.makeFirstResponder(nil) }
    }

    /// Back to your tab: the page back in the room at its size, and the
    /// window's stage yours again. A page you took over stays yours, and its
    /// agent waits, until you hand it back.
    func leave(in browser: Browser? = nil) {
        guard let shown = shownIn else { return }
        if let browser, ObjectIdentifier(browser) != shown { return }
        if let hosted { release(hosted.id) }
        shownIn = nil
        picked = nil
        let owner = Browsers.all.first { ObjectIdentifier($0) == shown }
        if let owner, let web = owner.active?.web, let window = owner.window, web.window === window {
            window.makeFirstResponder(web)
        } else if let owner {
            Self.handKeys(to: owner, tries: 10)
        }
    }

    /// The keys to the tab you went back to once its page is in the window
    /// again: the window's stage puts it back a turn or more after it is
    /// yours again, and back on the same tab nothing else hands them over
    /// (the window does on a change of tab). Never taken from whatever
    /// has them meanwhile.
    private static func handKeys(to owner: Browser, tries: Int) {
        guard owner.watchingAgent == false, let window = owner.window else { return }
        if let web = owner.active?.built, web.window === window {
            if window.firstResponder === window { window.makeFirstResponder(web) }
            return
        }
        guard tries > 0 else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { handKeys(to: owner, tries: tries - 1) }
    }

    /// A stage up in no window, or in `browser`'s with nothing on it yet,
    /// for a unit test.
    func openForTest(in browser: Browser? = nil) {
        guard Store.testing else { return }
        shownIn = browser.map(ObjectIdentifier.init) ?? ObjectIdentifier(AgentLab.self)
        shownBrowser = browser
    }

    /// The last agent done: nothing left to watch.
    func sessionsEnded() { close() }

    /// Gone: its watches ended and its page back in the room at its size.
    func close() {
        AgentWatch.shared.endAll()
        leave()
        // The next agent's steps start afresh.
        if let model = view?.model {
            model.steps = LabSteps()
            model.marks = LabMarks()
            model.tally = nil
            model.you = nil
        }
    }

    private func made() -> LabView {
        if let view { return view }
        let view = LabView(frame: NSRect(x: 0, y: 0, width: 1280, height: 800))
        view.model.press = { [weak self] in self?.pressed() }
        view.model.stop = { [weak self] in self?.stopShown() }
        view.model.leave = { [weak self] in self?.leave() }
        view.model.pick = { [weak self] id in self?.pick(id) }
        // Your clicks on the page, for the You mark and view_state. Agents'
        // clicks are handed to the page's view and never come this way.
        clicks = NSEvent.addLocalMonitorForEvents(matching: .leftMouseDown) { [weak self] event in
            MainActor.assumeIsolated { self?.clicked(event) }
            return event
        }
        self.view = view
        return view
    }

    // MARK: the page

    /// `tab`'s page on the stage, from the room. A page you have taken
    /// over stays until you hand it back or pick another yourself: it is
    /// yours still, as when you go back to a tab of your own (`leave`), and
    /// another agent that asks for you isn't kept waiting for it. A tab of
    /// yours in your window is left there. `byYou`: picked, and kept there
    /// while the agent works in its other tabs.
    @discardableResult
    func host(_ tab: Tab, client: String, byYou: Bool = false) -> Bool {
        guard isOpen else { return false }
        let view = made()
        if hosted === tab, view.stage.holds {
            self.client = client
            picked = byYou ? tab.id : nil
            refresh()
            return true
        }
        if let hosted, hosted !== tab, !byYou, AgentWatch.shared.held(hosted.id) { return false }
        // A page its agent left, asleep since (Sleep): its page again, in
        // the room at the size an agent's page has, before it is shown.
        if tab.agent, tab.wake() {
            PageRoom.headless.house(tab, size: AgentRules.viewport(width: nil, height: nil))
        }
        let web = tab.web
        guard web.window === PageRoom.headless.window || web.window === PageRoom.shared.window || stages(web) else { return false }
        if let hosted, hosted !== tab { release(hosted.id, staying: true) }
        // The room lays a headless page out at its own size, fixed, and a
        // live tab at the room's (PageRoom.house).
        if !stages(web) { hostedHeadless = web.autoresizingMask.isEmpty }
        hosted = tab
        self.client = client
        picked = byYou ? tab.id : nil
        view.stage.show(web)
        view.stage.showCards(of: shownBrowser, for: tab.id)
        if tab.agent { PageRoom.seen(web) }
        follow(tab)
        view.model.set(\.tally, nil)
        refresh()
        tallied()
        return true
    }

    /// The tab an agent works in now: on the stage, while you watch that
    /// agent, unless you picked another of its tabs and it is still open.
    func working(on tab: Tab, client: String) {
        let tabs = sessionTabs()
        guard isOpen, let hosted, tabs.contains(where: { $0 === hosted }), tabs.contains(where: { $0 === tab }) else { return }
        if let picked, picked != tab.id, sessionTabs().contains(where: { $0.id == picked }) { return }
        // Gone on in another space: its page is there, not here.
        if tab.asYou, let space = tab.agentSpace, let browser = shownBrowser, browser.agentSpaces.count > 1, space != browser.spaceID { return }
        host(tab, client: client)
    }

    /// One of the agent's tabs, picked: on the stage, the agent's own choice
    /// of tab unchanged.
    func pick(_ id: Tab.ID) {
        guard let tab = sessionTabs().first(where: { $0.id == id }) else { return }
        host(tab, client: client ?? session()?.name ?? "", byYou: true)
    }

    /// The page back in the room at its size, if it is the one shown.
    /// `staying`: another of its pages takes its place on the stage.
    func release(_ id: Tab.ID, staying: Bool = false) {
        guard let tab = hosted, tab.id == id, let view else { return }
        let here = view.stage.holds
        view.stage.restore()
        let size = tab.web.frame.size
        // The keys out of the page, and with them any password lock (#693).
        if tab.web.window?.firstResponder === tab.web { tab.web.window?.makeFirstResponder(nil) }
        hosted = nil
        client = nil
        // Looked at until now: a page its agent left sleeps by this (Sleep).
        if tab.agent { tab.touch() }
        if picked == id { picked = nil }
        follow(nil)
        view.stage.show(nil)
        if here {
            tab.web.removeFromSuperview()
            PageRoom.headless.house(tab, size: hostedHeadless ? size : nil)
        }
        refresh()
        // Nothing left on the stage: the window's own again.
        if !staying, shownIn != nil, here { shownIn = nil }
    }

    /// A page moved to another window: the one shown here taken by your
    /// window's stage, as a live tab is when you pick it, says so at once.
    func moved(_ web: WKWebView) {
        guard isOpen, let view, hosted?.web === web else { return }
        view.stage.needsLayout = true
        refresh()
    }

    /// The bar and the cover, for what is on the stage now.
    func refresh() {
        guard let view else { return }
        let tab = view.stage.holds ? hosted : nil
        let state = tab.flatMap { AgentWatch.shared.watch(for: $0.id) }
        let session = session()
        let who = client ?? session?.name
        view.say(client: who, ask: state?.ask, held: state?.held == true, hasPage: tab != nil)
        let model = view.model
        // No agent's any more (AgentDone): the page is yours to browse, no
        // Take Over needed.
        let free = tab != nil && session == nil
        // Taken over, a live page is the one your extensions find in front.
        if #available(macOS 15.4, *) {
            Extensions.bringForward(state?.held == true && tab?.asYou == true ? tab : nil, in: shownBrowser)
        }
        model.set(\.free, free)
        // Whose sign-ins a live page has, with more than one space.
        let spaces = shownBrowser?.agentSpaces ?? []
        model.set(\.place, tab?.asYou == true && spaces.count > 1 ? spaces.first { $0.id == tab?.agentSpace } : nil)
        if free { view.stage.cover.isHidden = true }
        view.stage.yours = free || (tab != nil && state?.held == true)
        model.set(\.busy, session?.busy ?? false)
        model.set(\.away, hosted != nil && tab == nil)
        model.set(\.shownTab, hosted?.id)
        model.set(\.address, hosted?.address)
        model.set(\.title, hosted.map { AgentPageRow.name(of: $0) } ?? "")
        model.set(\.loading, hosted?.loading ?? false)
        if let session { model.set(\.steps, session.steps) }
        model.set(\.tabs, sessionTabs().map { each in
            LabModel.TabItem(id: each.id, title: each.title.isEmpty ? (each.address?.host ?? "") : each.title,
                             icon: each.icon, shown: each === hosted)
        })
        view.needsLayout = true
    }

    /// Refreshed once, after whatever is changing now has changed.
    private func soon() {
        guard !refreshing else { return }
        refreshing = true
        DispatchQueue.main.async { [weak self] in
            self?.refreshing = false
            self?.refresh()
        }
    }

    /// The tab shown and its agent, watched for the bar: its title,
    /// address and loading, and whether the agent is working.
    private func follow(_ tab: Tab?) {
        following = []
        loading = nil
        guard let tab else { return }
        following.append(tab.objectWillChange.sink { [weak self] _ in MainActor.assumeIsolated { self?.soon() } })
        following.append(tab.nav.objectWillChange.sink { [weak self] _ in MainActor.assumeIsolated { self?.soon() } })
        if let session = session() {
            following.append(session.objectWillChange.sink { [weak self] _ in MainActor.assumeIsolated { self?.soon() } })
        }
        let model = view?.model
        loading = tab.web.observe(\.estimatedProgress, options: [.initial, .new]) { web, _ in
            MainActor.assumeIsolated { model?.set(\.progress, web.estimatedProgress) }
        }
    }

    /// The agent whose page is shown, or else the first let in.
    private func session() -> AgentSession? {
        let all = AgentControl.shared.sessions.filter { $0.consent.state == .allowed }
        // A page shown is its own agent's, or nobody's (AgentDone): never
        // another's, whose Stop the bar would be.
        if let hosted { return all.first { $0.own.contains(hosted.id) } }
        return all.first { $0.name == client } ?? all.first
    }

    /// The pages of that agent, or the one shown if it has none.
    private func sessionTabs() -> [Tab] {
        guard let session = session() else { return hosted.map { [$0] } ?? [] }
        return session.ownPages
    }

    // MARK: steps and marks

    /// A step begun, for the list: the marks of the one before go.
    func began(_ verb: String, _ request: [String: Any], tab: Tab.ID?) -> Int? {
        guard let model = view?.model else { return nil }
        model.marks.box = nil
        model.marks.keys = nil
        keysOf = nil
        return model.steps.begin(verb, target: LabSteps.target(verb, request), tab: tab, at: ProcessInfo.processInfo.systemUptime)
    }

    /// The element a step acts on, as found just before it acts; and for
    /// one typed into, what of the text may be shown.
    func located(_ step: Int?, _ element: [String: Any], typed: String?) {
        guard let step, let model = view?.model, element["role"] != nil else { return }
        model.steps.located(step, role: element["role"] as? String ?? "", name: element["name"] as? String ?? "",
                            secret: element["secret"] as? Bool == true, typed: typed)
    }

    func ended(_ step: Int?, error: String?) {
        guard let step, let model = view?.model else { return }
        model.steps.end(step, error: error, at: ProcessInfo.processInfo.systemUptime)
        tallied()
        // The keys a while longer, then gone.
        guard keysOf == step else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak self] in
            guard let self, self.keysOf == step else { return }
            self.keysOf = nil
            self.view?.model.marks.keys = nil
        }
    }

    enum Mark { case click, hover, drag, type, select, press }

    /// What the agent does on a page, marked over it while it is shown:
    /// `at` and `to` in the page's CSS pixels from its top left, `box` the
    /// element's as the page measured it just before.
    func mark(_ kind: Mark, on tab: Tab, at: CGPoint? = nil, to: CGPoint? = nil, box: CGRect? = nil,
              keys: String? = nil, step: Int? = nil) {
        guard isOpen, let model = view?.model else { return }
        var marks = model.marks
        if marks.tab != tab.id { marks = LabMarks(tab: tab.id) }
        marks.zoom = tab.web.pageZoom > 0 ? tab.web.pageZoom : 1
        if let box { marks.box = box }
        let point = at ?? box.map { CGPoint(x: $0.midX, y: $0.midY) }
        if let point, kind != .type {
            marks.pointer = point
            marks.moves += 1
        }
        switch kind {
        case .type:
            marks.keys = keys ?? model.steps.step(step)?.keys
            keysOf = step
        case .press:
            marks.keys = keys
            keysOf = step
        default:
            break
        }
        model.marks = marks
        // The ripple once the pointer is there, and a drag's far end after:
        // at once where nothing should move.
        let later: (@escaping @MainActor () -> Void) -> Void = { change in
            let there = Motion.duration(.slow)
            guard there > 0 else { return change() }
            DispatchQueue.main.asyncAfter(deadline: .now() + there) { MainActor.assumeIsolated { change() } }
        }
        if kind == .click {
            later { [weak model] in
                guard let model, model.marks.tab == tab.id else { return }
                model.marks.clicks += 1
            }
        }
        if kind == .drag, let to {
            later { [weak model] in
                guard let model, model.marks.tab == tab.id else { return }
                model.marks.pointer = to
                model.marks.moves += 1
            }
        }
    }

    /// The console's errors and the failed requests of the page shown,
    /// from its inspector, after each step.
    private func tallied() {
        guard let tab = hosted, let model = view?.model else { return }
        AgentControl.shared.tally(tab) { [weak self, weak model] tally in
            guard self?.hosted === tab else { return }
            model?.set(\.tally, tally)
        }
    }

    /// A click of yours: on the page shown, where the cover lets it through,
    /// kept as where you last clicked.
    func clicked(_ event: NSEvent) {
        guard isOpen, let view, let window = view.window, event.window === window, let tab = hosted, view.stage.holds,
              view.stage.cover.isHidden else { return }
        let stage = view.stage
        let spot = stage.convert(event.locationInWindow, from: nil)
        guard stage.screen.frame.contains(spot) else { return }
        let web = tab.web
        let inPage = web.convert(event.locationInWindow, from: nil)
        let zoom = web.pageZoom > 0 ? web.pageZoom : 1
        let css = CGPoint(x: inPage.x / zoom, y: (web.isFlipped ? inPage.y : web.bounds.height - inPage.y) / zoom)
        view.model.you = LabYou(tab: tab.id, point: css, zoom: zoom)
        web.evaluateJavaScript(PageScripts.youClicked(x: css.x, y: css.y), in: nil, in: Web.world) { _ in }
    }

    private func pressed() {
        guard let tab = hosted, let client = client ?? session()?.name else { return }
        AgentWatch.shared.press(tab, client: client)
    }

    /// Stop on the bar: the agent whose page is shown.
    private func stopShown() {
        guard let session = session() else { return }
        AgentControl.shared.stop(session)
    }

    /// The page given the keys, for you once you have taken it over; or
    /// taken from it when you hand it back.
    func keys(to web: WKWebView?) {
        guard let window = view?.window else { return }
        if let web, web.window === window { window.makeFirstResponder(web) } else if web == nil { window.makeFirstResponder(nil) }
    }
}

/// The stage's view in a window, while it watches an agent's page.
struct AgentStageHost: NSViewRepresentable {
    func makeNSView(context: Context) -> NSView {
        let box = NSView()
        let view = AgentLab.shared.stageView()
        view.removeFromSuperview()
        view.frame = box.bounds
        view.autoresizingMask = [.width, .height]
        box.addSubview(view)
        return box
    }

    func updateNSView(_ box: NSView, context: Context) {
        let view = AgentLab.shared.stageView()
        // After this pass, not in it: the model redraws views of its own.
        let tint = context.environment.spaceTint
        DispatchQueue.main.async { AgentLab.shared.wear(tint) }
        guard view.superview !== box else { return }
        view.removeFromSuperview()
        view.frame = box.bounds
        box.addSubview(view)
    }
}
