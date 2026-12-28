import SwiftUI
import WebKit

// The address bar above the page in the page's own colour (#1701, upstream
// #2685): the row takes the colour along the page's top edge, so a dark
// site isn't under a light bar. Off unless asked for (Settings › Appearance ›
// Address bar, with Above the page chosen).
//
// The colour is read from a picture of the page's top two points, taken once
// as a page first draws and once as it has all come in, never on a timer and
// never while the choice is off. The colour the row had stays until the next
// one is known: put back to the window's own in between, every link followed
// on a dark site was a flash of white.

/// A colour as a page has it, in sRGB from nought to one.
struct PageColour: Equatable {
    var red: Double
    var green: Double
    var blue: Double

    var color: Color { Color(.sRGB, red: red, green: green, blue: blue) }

    /// WCAG's relative luminance.
    var luminance: Double {
        func linear(_ c: Double) -> Double { c <= 0.04045 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4) }
        return 0.2126 * linear(red) + 0.7152 * linear(green) + 0.0722 * linear(blue)
    }

    func contrast(_ other: PageColour) -> Double {
        let (a, b) = (luminance, other.luminance)
        return (max(a, b) + 0.05) / (min(a, b) + 0.05)
    }

    /// This with a shade of black or white let through over it.
    func under(_ shade: Shade) -> PageColour {
        func mix(_ c: Double) -> Double { c + ((shade.black ? 0 : 1) - c) * shade.alpha }
        return PageColour(red: mix(red), green: mix(green), blue: mix(blue))
    }

    struct Shade: Equatable {
        var black: Bool
        var alpha: Double
        var color: Color { Color(.sRGB, white: black ? 0 : 1, opacity: alpha) }
    }

    /// The colour most of a strip is, its logos and links aside. None when
    /// no one colour is a third of it (a photograph, a gradient): a colour
    /// that is only a little of the page's top would match nothing in it.
    static func common(in image: CGImage) -> PageColour? {
        let w = image.width, h = image.height
        guard w > 0, h > 0, let srgb = CGColorSpace(name: CGColorSpace.sRGB) else { return nil }
        var pixels = [UInt8](repeating: 0, count: w * h * 4)
        let drawn = pixels.withUnsafeMutableBytes { raw in
            guard let context = CGContext(data: raw.baseAddress, width: w, height: h, bitsPerComponent: 8,
                                          bytesPerRow: w * 4, space: srgb,
                                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
            context.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
            return true
        }
        guard drawn else { return nil }
        var counts: [UInt32: Int] = [:]
        for i in stride(from: 0, to: pixels.count, by: 4) where pixels[i + 3] > 250 {
            counts[UInt32(pixels[i]) << 16 | UInt32(pixels[i + 1]) << 8 | UInt32(pixels[i + 2]), default: 0] += 1
        }
        guard let (key, count) = counts.max(by: { $0.value < $1.value }), count * 3 >= w * h else { return nil }
        return PageColour(red: Double(key >> 16 & 255) / 255, green: Double(key >> 8 & 255) / 255,
                          blue: Double(key & 255) / 255)
    }
}

/// What a row lying on a page's colour is drawn with: black or white,
/// whichever stands off it more, at the strength the row has on its own
/// ground and as much stronger as the colour needs. On a mid-tone even the
/// quiet ink is nearly solid. One of black and white is always over 4.58:1.
struct RowInk: Equatable {
    /// The least contrast of anything written in the row, on the colour
    /// itself or on a button's ground over it. A hair over WCAG's 4.5, for
    /// what rounding to eight bits takes.
    static let least = 4.56
    /// The same with Increase Contrast on: 7:1, or on a mid-tone, where
    /// neither black nor white is, all there is.
    static let leastMore = 7.06

    let ink: PageColour.Shade
    let muted: PageColour.Shade
    let hover: PageColour.Shade
    let wash: PageColour.Shade

    init(on page: PageColour, more: Bool = false) {
        let least = more ? RowInk.leastMore : RowInk.least
        let black = page.contrast(PageColour(red: 0, green: 0, blue: 0)) >= page.contrast(PageColour(red: 1, green: 1, blue: 1))
        // A button's ground is the ink let through, as everywhere, unless
        // that takes the ink under the least: then its opposite, which only
        // adds to it.
        func ground(_ alpha: Double) -> PageColour.Shade {
            let same = PageColour.Shade(black: black, alpha: alpha)
            return RowInk.contrast(.init(black: black, alpha: 1), on: page.under(same)) >= least
                ? same : .init(black: !black, alpha: alpha)
        }
        let hover = ground(more ? 0.09 : black ? 0.04 : 0.05), wash = ground(more ? 0.14 : black ? 0.07 : 0.08)
        let grounds = [page, page.under(hover), page.under(wash)]
        func strong(_ start: Double) -> PageColour.Shade {
            var alpha = start
            while alpha < 1, grounds.contains(where: { RowInk.contrast(.init(black: black, alpha: alpha), on: $0) < least }) {
                alpha += 0.01
            }
            return .init(black: black, alpha: min(alpha, 1))
        }
        // Palette's ink and Greys' muted, as black or white let through.
        ink = strong(black ? 0.91 : 0.93)
        muted = strong(more ? (black ? 0.80 : 0.88) : black ? 0.647 : 0.5955)
        self.hover = hover
        self.wash = wash
    }

    static func contrast(_ shade: PageColour.Shade, on ground: PageColour) -> Double {
        ground.under(shade).contrast(ground)
    }
}

/// The colour along the top of a tab's page, for the row above it. An
/// object of its own, so that a new one draws the row again and not
/// everything that watches the tab.
@MainActor
final class PageTint: ObservableObject {
    /// None before the first page has drawn, and for a page whose top has
    /// no one colour.
    @Published private(set) var colour: PageColour?

    /// For a window with no tab in front.
    static let none = PageTint()

    /// Whether the page has changed since the colour was read.
    private var stale = true
    private var asked = 0
    private var later: DispatchWorkItem?
    /// How many pictures have been taken, for the tests.
    private(set) var pictures = 0

    /// Whether rows take it at all: the choice is on, and there is a row.
    static var wanted: Bool {
        let prefs = Shared.prefs
        return prefs.pageColourAddress && prefs.addressLine && prefs.addressPlace == .page
    }

    /// The page drew something new: read it now, or once it is in a window
    /// with the choice on.
    func changed(_ web: PageView?) {
        stale = true
        refresh(web)
    }

    /// The page may look another way in a moment: it moved to another
    /// address of its own, or the window went dark. Once it has had time to.
    func changesSoon(_ web: PageView?) {
        stale = true
        later?.cancel()
        guard PageTint.wanted else { return }
        let work = DispatchWorkItem { [weak self, weak web] in
            MainActor.assumeIsolated { self?.changed(web) }
        }
        later = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4, execute: work)
    }

    /// Reads it if it isn't known. A page never yet drawn is opaque white
    /// to a picture, and one in no window has nothing to picture: both are
    /// asked again as they come in.
    func refresh(_ web: PageView?) {
        guard stale, PageTint.wanted, let web, !web.unpainted, web.window != nil, web.bounds.width > 8, web.url != nil else { return }
        stale = false
        asked += 1
        pictures += 1
        let ask = asked
        let config = WKSnapshotConfiguration()
        config.rect = CGRect(x: 0, y: web.isFlipped ? 0 : web.bounds.height - 2, width: web.bounds.width, height: 2)
        config.snapshotWidth = 96
        web.takeSnapshot(with: config) { [weak self] image, _ in
            MainActor.assumeIsolated {
                // A later page's picture is on its way: this is the old one's.
                guard let self, self.asked == ask else { return }
                guard let image = image?.cgImage(forProposedRect: nil, context: nil, hints: nil) else {
                    self.stale = true
                    return
                }
                self.set(PageColour.common(in: image))
            }
        }
    }

    /// Something of Lun's own is over the page or in its place, or the page
    /// is gone: the row is the window's again.
    func clear() {
        asked += 1
        stale = true
        set(nil)
    }

    /// One page's colour fades into the next's. Another tab's is another
    /// object, and is there at once, as its page is.
    private func set(_ new: PageColour?) {
        guard new != colour else { return }
        withAnimation(Motion.dissolve) { colour = new }
    }
}
