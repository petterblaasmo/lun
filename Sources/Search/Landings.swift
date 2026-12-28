import SwiftUI

/// Where something just landed without coming to the front — a link opened
/// behind the page, a peek kept as a tab, a tab sent to another space — for
/// that place to warm once in the space's colour (Warmth, Motion.warm): the
/// tab's row or pill, the heading of the folded group it went into, or the
/// space's button.
///
/// Nobody watches this. The row is made as its tab comes, the headings and
/// the space buttons are drawn again as the tabs change, and each asks then:
/// at rest it is a look in an empty list. A row scrolled out of sight isn't
/// there to ask, and nothing glows for it.
@MainActor
final class Landings {
    private struct Landing {
        let beat: Int
        let at: TimeInterval
        var begun = false
    }

    private var landed: [UUID: Landing] = [:]
    private var beats = 0
    /// The time, which a test tells instead.
    var now: () -> TimeInterval = { ProcessInfo.processInfo.systemUptime }

    /// `place`: a tab, a group or a space.
    func land(on place: UUID) {
        let now = now()
        landed = landed.filter { now - $0.value.at < Motion.warmth }
        beats += 1
        landed[place] = Landing(beat: beats, at: now)
    }

    /// The landing there, for as long as it glows; another one there is
    /// another number.
    func beat(on place: UUID) -> Int? {
        guard !landed.isEmpty, !Motion.instant, let landing = landed[place], now() - landing.at < Motion.warmth
        else { return nil }
        return landing.beat
    }

    /// The glow of landing `beat` starts: false when it has already, for a
    /// row made again while it lasts.
    func begin(_ beat: Int, on place: UUID) -> Bool {
        guard let landing = landed[place], landing.beat == beat, !landing.begun else { return false }
        landed[place]?.begun = true
        return true
    }
}

extension Browser {
    /// `tab` came in behind the page, or, `front`, as the one on screen.
    /// Only for what a hand did: a script's or an agent's tab doesn't glow,
    /// and restoring, importing and syncing never come by here. Inside a
    /// folded group it is the heading in sight that glows.
    func landed(_ tab: Tab, front: Bool = false) {
        guard !tab.bench, tabs.contains(where: { $0.id == tab.id }), front || !visibleTabIDs.contains(tab.id) else { return }
        landings.land(on: (front ? nil : foldedHeading(over: tab)) ?? tab.id)
    }

    /// The outermost folded group `tab` is in: the one whose heading shows.
    private func foldedHeading(over tab: Tab) -> UUID? {
        guard let group = group(of: tab) else { return nil }
        let around = [group] + GroupTree.ancestors(of: group, in: tabGroups)
        return around.last { id in tabGroups.first { $0.id == id }?.collapsed == true }
    }

    /// The glow on `place`, while something has just landed there: over its
    /// ground, under what it says.
    @ViewBuilder
    func warmth(on place: UUID, corner: CGFloat = 10) -> some View {
        if let beat = landings.beat(on: place) {
            Warmth(landings: landings, place: place, beat: beat, tint: washSpace.tint, corner: corner).id(beat)
        }
    }
}

/// One glow: up quickly to a wash of `tint`, and slowly gone (Motion.warm).
struct Warmth: View {
    let landings: Landings
    let place: UUID
    let beat: Int
    let tint: Color?
    var corner: CGFloat = 10
    @State private var lit = false

    var body: some View {
        let warm = Motion.warm
        RoundedRectangle(cornerRadius: corner, style: .continuous)
            .fill(Palette.accent(tint))
            .keyframeAnimator(initialValue: 0.0, trigger: lit) { wash, level in
                wash.opacity(level)
            } keyframes: { _ in
                CubicKeyframe(warm.peak, duration: warm.up)
                CubicKeyframe(0, duration: warm.down)
            }
            .allowsHitTesting(false)
            .accessibilityHidden(true)
            .onAppear { if landings.begin(beat, on: place) { lit = true } }
    }
}
