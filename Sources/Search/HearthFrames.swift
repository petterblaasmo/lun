#if BENCH
import AppKit
import QuartzCore
import WebKit

/// The glow under a page with nothing to show yet (Hearth), as Core Animation
/// shows it: the bench's `hearth`, test runs only (Tests/hearth.py).
///
/// Each web page on a stage, in the browser's window and the small ones: how
/// much of the glow and how much of the page is seen, whether the glow is
/// under the page, and whether it breathes. "watch" writes that down at every
/// display frame until "stop" gives it all back, each frame with its time in
/// ms. "stage" stages the browser's window first, off every screen
/// (FoldFrames.stage), or a hidden probe's pages are never drawn; pages that
/// come later are told, as they come, that they are in sight. "looked" has
/// the glow breathe although the app is hidden, as it does in front.
@MainActor
enum HearthFrames {
    private final class Ticker: NSObject {
        var tick: () -> Void = {}
        @objc func step(_ link: CADisplayLink) { tick() }
    }

    private static let ticker = Ticker()
    private static var link: CADisplayLink?
    private static var log: [[String: Any]] = []

    static func run(_ browser: Browser, _ request: [String: Any]) -> [String: Any] {
        guard Store.testing, NSApp.isHidden, let window = browser.window else { return ["error": "hearth is for hidden test runs"] }
        if request["stage"] as? Bool == true, !FoldFrames.stage(window) { return ["error": "the window would have shown"] }
        if request["looked"] as? Bool == true { Breath.looked = { _ in true } }
        if request.keys.contains("reduceMotion") { Motion.testReduceMotion = request["reduceMotion"] as? Bool }
        if request["watch"] as? Bool == true {
            link?.invalidate()
            log = []
            let began = CACurrentMediaTime()
            ticker.tick = { [weak browser] in
                guard let browser else { return }
                log.append(["t": ((CACurrentMediaTime() - began) * 10_000).rounded() / 10, "pages": pages(browser)])
            }
            link = (NSScreen.main ?? NSScreen.screens[0]).displayLink(target: ticker, selector: #selector(Ticker.step(_:)))
            link?.add(to: .main, forMode: .common)
        }
        var out: [String: Any] = ["pages": pages(browser)]
        if request["stop"] as? Bool == true {
            link?.invalidate()
            link = nil
            out["frames"] = log
            log = []
        }
        return out
    }

    private static func pages(_ browser: Browser) -> [[String: Any]] {
        var found: [[String: Any]] = []
        func walk(_ view: NSView, _ windowName: String) {
            if let stage = view as? StageView, let web = stage.subviews.first(where: { $0 is PageView }) as? PageView {
                if view.window?.isVisible == true, Web.occlusionDetection(web) { Web.occlusionDetection(web, enabled: false) }
                let glow = stage.subviews.first { $0 is Hearth } as? Hearth
                let order = stage.subviews.firstIndex { $0 === web } ?? 0
                found.append(["in": windowName, "path": (web.url ?? Browsers.all.lazy.flatMap(\.tabs).first { $0.built === web }?.address)?.path() ?? "",
                              "page": seen(web), "loading": web.isLoading, "up": glow != nil, "glow": glow.map(seen) ?? 0,
                              "under": glow.flatMap { glow in stage.subviews.firstIndex { $0 === glow } }.map { $0 < order } ?? true,
                              "breathes": glow?.glow.animation(forKey: "breath") != nil,
                              "fills": glow.map { $0.frame == stage.bounds } ?? true])
            }
            view.subviews.forEach { walk($0, windowName) }
        }
        browser.window?.contentView.map { walk($0, "browser") }
        for little in LittleWindow.all { little.window.contentView.map { walk($0, "little") } }
        return found
    }

    private static func seen(_ view: NSView) -> Double {
        // Nothing presented: put in this turn, and not on screen yet.
        guard let layer = view.layer?.presentation(), !view.isHiddenOrHasHiddenAncestor else { return 0 }
        return Double(layer.opacity)
    }
}
#endif
