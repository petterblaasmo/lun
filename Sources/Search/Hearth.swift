import AppKit
import Combine
import SwiftUI

/// A page with nothing to show yet has a hearth: a low glow along its foot,
/// in the space's colour, that breathes as the glow under a new tab's field
/// does (Breath) until the page comes in over it. It says that Lun is at
/// work, and nothing about what the page will look like.
///
/// It lies under the page's view, never over it. A page that has drawn
/// nothing is kept unseen (PageView.holdForFirstFrame) and fades in once it
/// has, so the first drawing covers the glow by itself, and nothing waits
/// for the glow to be taken away.
final class Hearth: Breath.Lung {
    var tint: Color? {
        didSet {
            guard tint != oldValue else { return }
            effectiveAppearance.performAsCurrentDrawingAppearance { colour() }
        }
    }

    private let light = CAGradientLayer()

    /// How strong the glow is from its middle out to its edge: a cosine
    /// squared, flat at both ends, so neither a core nor a rim is seen.
    private static let falloff: [CGFloat] = (0...8).map { pow(cos(CGFloat($0) / 8 * .pi / 2), 2) }

    init() {
        super.init(glow: light)
        // An ellipse wider than the page, cut where the page ends.
        clipsToBounds = true
        light.type = .radial
        light.startPoint = CGPoint(x: 0.5, y: 0.5)
        light.endPoint = CGPoint(x: 1, y: 1)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func lay() {
        light.bounds = CGRect(x: 0, y: 0, width: bounds.width * Metrics.hearth.across, height: bounds.height * Metrics.hearth.high)
        light.position = CGPoint(x: bounds.midX, y: bounds.minY)
    }

    override func colour() {
        let dark = effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
        let most = dark ? Palette.hearth.dark : Palette.hearth.light
        let colour = NSColor(Palette.accent(tint)).cgColor
        light.colors = Self.falloff.compactMap { colour.copy(alpha: colour.alpha * most * $0) }
    }
}

/// When a page has its hearth: worked out from what is known of the page and
/// the clock handed in, and nothing else.
struct HearthWait {
    enum Drawing { case nothing, arriving, drawn }

    struct Page: Equatable {
        /// Loading, or waiting its turn to (Tab.loading).
        var loading = false
        var drawing = Drawing.nothing
        /// What went wrong is said in the page's place.
        var failed = false
        /// The page as it was left is over it while it wakes (Tab.cover):
        /// that is already something to look at.
        var pictured = false
        /// On a stage in a window.
        var staged = false
    }

    enum Step: Equatable {
        case none
        /// Nothing yet: look again in this long.
        case wait(TimeInterval)
        case glow
    }

    /// Since when the page has been looked at with nothing on it.
    private var since: TimeInterval?
    /// It has had its glow. Taken to another stage, a peek kept as a tab or
    /// a tab come back to, it has it there from the first: it isn't quick.
    private(set) var lit = false

    mutating func look(at page: Page, now: TimeInterval) -> Step {
        let coming = page.loading || page.drawing == .arriving
        guard coming, page.drawing != .drawn, !page.failed, !page.pictured else {
            since = nil
            lit = false
            return .none
        }
        // The first drawing already on its way to the window is too close to
        // begin for, and not there yet, so what glows goes on.
        guard page.staged, lit || page.drawing == .nothing else {
            since = nil
            return .none
        }
        if lit { return .glow }
        let began = since ?? now
        since = began
        let left = Motion.hearthAfter - (now - began)
        guard left <= 0 else { return .wait(left) }
        lit = true
        return .glow
    }
}

/// Keeps one page's hearth: made with the page's view, and let go of once
/// the page has drawn. Until the glow is wanted there is nothing here but a
/// look at the clock.
@MainActor
final class HearthKeeper {
    private weak var web: PageView?
    private weak var tab: Tab?
    private var page = HearthWait.Page()
    private var wait = HearthWait()
    private(set) var glow: Hearth?
    private var told: AnyCancellable?
    private var due: DispatchWorkItem?
    private var asked = false

    init(_ web: PageView, of tab: Tab) {
        self.web = web
        self.tab = tab
        told = tab.$loading.combineLatest(tab.$failure, tab.$cover).sink { [weak self] loading, failure, cover in
            guard let self else { return }
            page.loading = loading
            page.failed = failure != nil
            page.pictured = cover != nil
            soon()
        }
    }

    /// In the next turn, not in this one. WebKit says that a load is over
    /// just before it says how it went, and between the two a page about to
    /// come in was one with nothing coming.
    private func soon() {
        guard !asked else { return }
        asked = true
        DispatchQueue.main.async { [weak self] in
            self?.asked = false
            self?.look()
        }
    }

    /// The glow as it should be now. Asked by the stage at every layout with
    /// the page on it, so what changes nothing does nothing.
    func look() {
        guard let web, page.drawing != .drawn else { return }
        let stage = web.superview as? StageView
        page.drawing = web.arriving ? .arriving : web.unpainted ? .nothing : .drawn
        // Not in a peek, which has bones of its own (PeekSkeleton).
        page.staged = stage?.window != nil && (tab?.delegate as? Browser)?.peekTab !== tab
        switch wait.look(at: page, now: CACurrentMediaTime()) {
        case .none:
            // Off the stage and still coming, it is kept to go on from.
            if wait.lit { glow?.removeFromSuperview() } else { out() }
        case .wait(let left): again(in: left)
        case .glow: if let stage { light(web, on: stage) }
        }
    }

    private func again(in left: TimeInterval) {
        guard due == nil else { return }
        let work = DispatchWorkItem { [weak self] in
            self?.due = nil
            self?.look()
        }
        due = work
        DispatchQueue.main.asyncAfter(deadline: .now() + left, execute: work)
    }

    private func light(_ web: PageView, on stage: StageView) {
        let fresh = glow == nil
        let glow = glow ?? Hearth()
        self.glow = glow
        glow.tint = stage.tint
        guard glow.superview !== stage else { return }
        glow.frame = stage.bounds
        glow.autoresizingMask = [.width, .height]
        stage.addSubview(glow, positioned: .below, relativeTo: web)
        // Come to with the page, it is as it was on the stage it left.
        guard fresh, Motion.duration(.dissolve) > 0 else { return }
        glow.alphaValue = 0
        Motion.run(.dissolve) { glow.animator().alphaValue = 1 }
    }

    /// Nothing to wait for any more, and no page either: stopped, or failed.
    private func out() {
        due?.cancel()
        due = nil
        guard let glow else { return }
        self.glow = nil
        guard glow.window != nil else { return glow.removeFromSuperview() }
        Motion.run(.reveal, { glow.animator().alphaValue = 0 }, then: { glow.removeFromSuperview() })
    }

    /// The page has begun to fade in over it (PageView.showFirstFrame). It
    /// stays as it is until the page is all there, so that what is seen goes
    /// from the one to the other and never by way of the bare ground; then
    /// it is gone, and this with it.
    func drawn() {
        page.drawing = .drawn
        told = nil
        due?.cancel()
        due = nil
        guard glow != nil, PageView.fadeIn > 0 else { return done() }
        DispatchQueue.main.asyncAfter(deadline: .now() + PageView.fadeIn + PageRide.frame * 2) { [self] in done() }
    }

    private func done() {
        glow?.removeFromSuperview()
        glow = nil
        web?.hearth = nil
    }
}
