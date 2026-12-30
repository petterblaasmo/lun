// A new download's file, thrown from where it was clicked into the downloads
// button (#1552, after the pulse of #830). Settings › Appearance › Motion ›
// Animate downloads; off unless turned on, and skipped with Reduce Motion,
// where the pulse alone stays and the Saved line says when the file is in.
//
// The numbers were settled in a sketch at the window's real size: a file's
// own Finder icon, gliding along a gentle curve for 600 ms, fading
// in over the first fifth so it lifts out of the click rather than popping up
// on it, swelling to half again its size at the top and landing at half. Then
// the button's own pulse, and once the file is in, a check for a moment.
//
// That is a pleasure the first time and long the hundredth. The first few
// downloads are thrown in full; after them the file goes straighter, without
// the swell, in 380 ms: still seen to land, and out of the way.
//
// With the column folded away there is no button to land on: a small tab
// comes in at the window's edge, beside where the column would be, takes the
// file and its ring, and once the download is in goes back out the way it
// came.

import AppKit
import SwiftUI
import UniformTypeIdentifiers
import WebKit

enum DownloadFlight {
    /// How far the curve bows up: its bend stands twice this above the
    /// higher end, the click or the button.
    static let lift: CGFloat = 90
    /// Never closer than this to the window's top: in the strip across the
    /// top the button is only 26 pt down, and a full rise left the window.
    static let roof: CGFloat = 6
    /// How many are thrown in full before the short one, and where the count
    /// is kept: on this Mac, for every window and profile together.
    static let full = 5
    static let countKey = "motion.downloads.thrown"
    /// The short one's rise.
    static let shortLift: CGFloat = lift / 2

    static func isShort(in store: UserDefaults = Store.settings) -> Bool {
        store.integer(forKey: countKey) >= full
    }

    /// One more thrown. Counted no further than it is asked about.
    static func threw(in store: UserDefaults = Store.settings) {
        let count = store.integer(forKey: countKey)
        if count < full { store.set(count + 1, forKey: countKey) }
    }

    /// The parts of the flight it takes to appear, and to go into the button.
    static let fadeIn: CGFloat = 0.2
    static let fadeOut: CGFloat = 0.12
    /// Its size at the top of the arc, and on landing, against its own.
    static let swell: CGFloat = 1.55
    static let landing: CGFloat = 0.5
    static let iconSize: CGFloat = 32
    /// A press older than this didn't start the download (a redirect or a
    /// page's script did, later): nothing is thrown, and the pulse plays.
    static let pressAge: CFTimeInterval = 2
    /// How long the check stays once the file is in, before it fades
    /// (Motion.checkFade).
    static let check: Double = 0.16 + 0.9
    /// The tab at the window's edge: its size, and the same distance from
    /// the side and the bottom.
    static let edgeSize: CGFloat = 24
    static let edgeInset: CGFloat = 12
    /// How far the link bubble at the page's foot moves over while the tab
    /// is there, which stands where the bubble's corner is (LinkBubble).
    static let edgeRoom: CGFloat = edgeSize + 10

    /// Where the file is at `t` (0…1), along a gentle curve that bows up
    /// toward a point `lift` × 2 above the higher end, easing out of the
    /// click and into the button: a glide, as the interface's own things
    /// move, rather than a throw.
    static func point(from a: CGPoint, to b: CGPoint, at t: CGFloat, lift: CGFloat = lift) -> CGPoint {
        let e = glide(t), u = 1 - e
        let bend = CGPoint(x: (a.x + b.x) / 2, y: max(roof, min(a.y, b.y) - lift * 2))
        return CGPoint(x: u * u * a.x + 2 * u * e * bend.x + e * e * b.x,
                       y: u * u * a.y + 2 * u * e * bend.y + e * e * b.y)
    }

    /// Slow off, quick through the middle, slow in.
    static func glide(_ t: CGFloat) -> CGFloat {
        t < 0.5 ? 4 * t * t * t : 1 - pow(-2 * t + 2, 3) / 2
    }

    /// Its size at `t`: from its own toward `landing`, swollen at the top
    /// unless it is the short one.
    static func scale(at t: CGFloat, short: Bool = false) -> CGFloat {
        let base = 1 + (landing - 1) * t
        return short ? base : base * (1 + (swell - 1) * sin(.pi * min(1, t * 1.15)))
    }

    /// Fading in as it lifts off, out as it goes into the button.
    static func opacity(at t: CGFloat) -> Double {
        let coming = 1 - pow(1 - min(1, t / fadeIn), 2)
        let going = t > 1 - fadeOut ? (1 - t) / fadeOut : 1
        return Double(max(0, min(coming, going)))
    }
}

/// A file on its way to the downloads button.
struct DownloadTrip: Equatable {
    let id = UUID()
    /// Where the press was, in the window's top-left points.
    let from: CGPoint
    let icon: NSImage
    let began = Date()
    let duration: Double
    /// To the tab at the window's edge, the column folded away.
    let edge: Bool
    /// Seen a few times by now (DownloadFlight.isShort).
    let short: Bool

    static func == (a: DownloadTrip, b: DownloadTrip) -> Bool { a.id == b.id }
}

/// The downloads button a window shows, for a flight to aim at. Held, not
/// drawn from: it moves as it comes in, and the flight follows it there.
final class DoorSpot {
    weak var view: NSView?

    /// Its frame in its window's top-left points; nil while it isn't shown.
    var frame: CGRect? {
        guard let view, let window = view.window, let content = window.contentView,
              !view.isHiddenOrHasHiddenAncestor else { return nil }
        let rect = view.convert(view.bounds, to: nil)
        let frame = CGRect(x: rect.minX, y: content.bounds.height - rect.maxY, width: rect.width, height: rect.height)
        // Slid out of the window with the column: not shown.
        return frame.intersects(content.bounds) ? frame : nil
    }
}

extension Browser {
    /// A download just begun in this window: thrown from the press that
    /// started it, if one did a moment ago.
    func launchFlight(for download: WKDownload) {
        guard prefs.animatesDownloads, !Motion.reduced, !isPopup, let press = lastPress,
              CACurrentMediaTime() - press.time < DownloadFlight.pressAge,
              window?.isVisible == true else { return }
        // One press, one flight: a second download a page starts on its own
        // isn't thrown from the same spot.
        lastPress = nil
        let ext = download.originalRequest?.url?.pathExtension ?? ""
        let type = ext.isEmpty ? UTType.data : (UTType(filenameExtension: ext) ?? .data)
        // The row above the page keeps the button, the column folded or not.
        let edge = folded && !peeking && !layout.toolbar
        let short = DownloadFlight.isShort()
        let trip = DownloadTrip(from: press.at, icon: NSWorkspace.shared.icon(for: type),
                                duration: Motion.flight(short: short), edge: edge, short: short)
        DownloadFlight.threw()
        if edge { withAnimation(Motion.edgeIn) { downloadsEdge = true } }
        flight = trip
        DispatchQueue.main.asyncAfter(deadline: .now() + trip.duration) { [weak self] in
            guard let self, self.flight == trip else { return }
            self.flight = nil
            self.doorBeat += 1
        }
    }
}

/// Over the whole window, taking no clicks: the file on its way, and the
/// tab at the window's edge while the column is folded away.
struct DownloadFlightLayer: View {
    @ObservedObject var browser: Browser
    @ObservedObject var fetches: Fetches
    /// The column on the right: the edge tab comes in there.
    let onRight: Bool

    var body: some View {
        GeometryReader { box in
            let origin = box.frame(in: .global).origin
            ZStack(alignment: .topLeading) {
                if browser.downloadsEdge {
                    DownloadsEdge(browser: browser, fetches: fetches)
                        .position(edgeCenter(in: box.size))
                        .transition(.bar(onRight ? .trailing : .leading))
                }
                if let trip = browser.flight {
                    TimelineView(.animation) { context in
                        let t = CGFloat(min(1, max(0, context.date.timeIntervalSince(trip.began) / trip.duration)))
                        let from = CGPoint(x: trip.from.x - origin.x, y: trip.from.y - origin.y)
                        let to = target(for: trip, origin: origin, size: box.size)
                        Image(nsImage: trip.icon)
                            .resizable()
                            .frame(width: DownloadFlight.iconSize, height: DownloadFlight.iconSize)
                            .carriedShadow()
                            .scaleEffect(DownloadFlight.scale(at: DownloadFlight.glide(t), short: trip.short))
                            .opacity(DownloadFlight.opacity(at: t))
                            .position(DownloadFlight.point(from: from, to: to, at: t,
                                                          lift: trip.short ? DownloadFlight.shortLift : DownloadFlight.lift))
                    }
                }
            }
            .frame(width: box.size.width, height: box.size.height, alignment: .topLeading)
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
        // The file in: the edge tab shows its check, then goes out the way
        // it came. A failure, or the column back out, takes it at once.
        .onChange(of: fetches.done) { _, done in
            guard done, browser.downloadsEdge else { return }
            DispatchQueue.main.asyncAfter(deadline: .now() + DownloadFlight.check) {
                withAnimation(Motion.edgeOut) { browser.downloadsEdge = false }
            }
        }
        .onChange(of: fetches.showing) { _, showing in
            if !showing, browser.downloadsEdge { browser.downloadsEdge = false }
        }
        .onChange(of: browser.folded) { _, folded in
            if !folded, browser.downloadsEdge { browser.downloadsEdge = false }
        }
    }

    private func edgeCenter(in size: CGSize) -> CGPoint {
        let inset = DownloadFlight.edgeInset + DownloadFlight.edgeSize / 2
        return CGPoint(x: onRight ? size.width - inset : inset, y: size.height - inset)
    }

    /// The button's middle, wherever it has got to; the edge tab's with the
    /// column folded, or with no button shown.
    private func target(for trip: DownloadTrip, origin: CGPoint, size: CGSize) -> CGPoint {
        if !trip.edge, let frame = browser.doorSpot.frame {
            return CGPoint(x: frame.midX - origin.x, y: frame.midY - origin.y)
        }
        return edgeCenter(in: size)
    }
}

/// The downloads button's stand-in at the window's edge, the column folded
/// away: what the button would show, on the ground the Saved line has.
private struct DownloadsEdge: View {
    @ObservedObject var browser: Browser
    @ObservedObject var fetches: Fetches

    var body: some View {
        FetchGlyph(fetches: fetches, check: true)
            .keyframeAnimator(initialValue: CGFloat(1), trigger: browser.doorBeat) { icon, scale in
                icon.scaleEffect(scale)
            } keyframes: { _ in
                let pulse = Motion.pulse()
                CubicKeyframe(pulse.peak, duration: pulse.up)
                CubicKeyframe(1, duration: pulse.down)
            }
            .frame(width: DownloadFlight.edgeSize, height: DownloadFlight.edgeSize)
            .elevated(.float, in: RoundedRectangle(cornerRadius: Radius.control, style: .continuous), fill: Palette.ground)
            .animation(Motion.quick, value: fetches.done)
            .animation(Motion.quick, value: fetches.showing)
    }
}
