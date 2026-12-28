#if BENCH
import AppKit
import QuartzCore

/// Split View opening, closing and changing, in a window that is drawn but
/// never seen (FoldFrames.stage): Bench "split film". Test runs only, in a
/// probe started hidden.
///
/// "act" is another split action, taken a moment after the film begins. For
/// `seconds` from then every display frame says where each page is drawn and
/// where it is laid out, and the pictures over them. With "at" (seconds after
/// the pages set off) and "path", the window is pictured as it is then.
@MainActor
enum SplitFrames {
    private final class Ticker: NSObject {
        var look: (CFTimeInterval) -> Void = { _ in }
        @objc func tick(_ link: CADisplayLink) { look(link.timestamp) }
    }

    static func stage(in window: NSWindow?) -> PaneStage? {
        func find(_ view: NSView) -> PaneStage? {
            if let stage = view as? PaneStage { return stage }
            for sub in view.subviews { if let found = find(sub) { return found } }
            return nil
        }
        return window?.contentView?.superview.flatMap(find)
    }

    static func run(_ browser: Browser, _ request: [String: Any], act: @escaping ([String: Any]) -> Void,
                    _ answer: @escaping ([String: Any]) -> Void) {
        guard NSApp.isHidden else { answer(["error": "split film needs a probe started hidden"]); return }
        guard let window = browser.window, let wanted = request["act"] as? [String: Any] else {
            answer(["error": "split film needs a window and an act"]); return
        }
        if request.keys.contains("reduceMotion") { Motion.testReduceMotion = request["reduceMotion"] as? Bool }
        guard FoldFrames.stage(window) else { answer(["error": "the window would have shown"]); return }
        let seconds = min(3, request["seconds"] as? Double ?? 0.8)
        // The pages drawn where they are first, as in a window on screen.
        DispatchQueue.main.asyncAfter(deadline: .now() + (request["settle"] as? Double ?? 0.6)) {
            var frames: [[String: Any]] = []
            var began: CFTimeInterval = 0
            var moved: CFTimeInterval?
            var still = (request["at"] as? Double).flatMap { at in (request["path"] as? String).map { (at: at, path: $0) } }
            let wait = still.map { $0.at + 0.2 } ?? 0
            let ticker = Ticker()
            ticker.look = { at in
                guard began > 0, let stage = stage(in: window) else { return }
                var moment = stage.moment
                moment["t"] = ((at - began) * 10000).rounded() / 10
                frames.append(moment)
                if moved == nil, (moment["pictures"] as? [Any])?.isEmpty == false { moved = at }
                // Counted from when the pages set off, which a busy Mac puts
                // off; where nothing does, a moment is let go by for it.
                if let wanted = still, case let due = (moved ?? began + 0.2) + wanted.at, at >= due {
                    still = nil
                    picture(window, to: wanted.path, scale: request["scale"] as? Double ?? 2, at: due)
                }
            }
            let link = (NSScreen.main ?? NSScreen.screens[0]).displayLink(target: ticker, selector: #selector(Ticker.tick(_:)))
            link.preferredFrameRateRange = CAFrameRateRange(minimum: 80, maximum: 120, preferred: 120)
            link.add(to: .main, forMode: .common)
            began = CACurrentMediaTime()
            act(wanted)
            DispatchQueue.main.asyncAfter(deadline: .now() + wait + seconds) {
                link.invalidate()
                answer(["frames": frames, "end": stage(in: window)?.moment ?? [:],
                        "hz": window.screen?.maximumFramesPerSecond ?? NSScreen.main?.maximumFramesPerSecond ?? 0])
            }
        }
    }

    /// The window as the window server puts it together at `time`, moves half
    /// way included (LayerPicture): `render(in:)` knows neither where
    /// something is on its way nor which of two pages is over the other.
    private static func picture(_ window: NSWindow, to path: String, scale: Double, at time: CFTimeInterval) {
        guard let top = window.contentView?.superview?.layer else { return }
        CATransaction.flush()
        if let image = LayerPicture.window(top, scale: scale, at: time),
           let data = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]) {
            try? data.write(to: URL(fileURLWithPath: path))
        }
    }
}
#endif
