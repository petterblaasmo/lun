import AppKit
import QuartzCore
import WebKit

/// What comes in over the pages and goes out again (the find bar, the
/// accounts under a sign-in box, Apple Passwords' code card: SlidingHost),
/// followed frame by frame as Core Animation shows it (Bench "slideframes",
/// Tests/find_bar_motion.py). The window is staged first, off every screen
/// (FoldFrames.stage), or a hidden probe draws nothing.
///
/// "acts" are done at their time, in ms from the start: [[0, "find"],
/// [90, "esc"], [180, "find"]]. "find", "esc" and "type:x" are keys pressed
/// on the app as a whole, so they go where a real one would; "offer" and
/// "drop" put up and take down the list under a box, "pair" and "cancel" the
/// code card; "resize:-200" takes that much off the window's width.
///
/// For each frame until "span": where the host is, how much it shows, what a
/// press on it would land on, who has the keys, and what its field says.
/// "picture": {"at": ms, "path", "box": [x, y, width, height]} saves the
/// window as shown at that frame, from its top left. One to a run: it takes
/// longer than a frame to draw. The page is WebKit's own picture of it, laid
/// where it is for the run: what another process draws isn't in our layers.
@MainActor
enum SlideFrames {
    private final class Ticker: NSObject {
        var tick: (CADisplayLink) -> Void = { _ in }
        @objc func step(_ link: CADisplayLink) { tick(link) }
    }

    static func run(_ browser: Browser, _ request: [String: Any], _ answer: @escaping ([String: Any]) -> Void) {
        guard NSApp.isHidden, let window = browser.window, let root = window.contentView?.superview, let top = root.layer
        else { answer(["error": "slideframes needs a probe started hidden"]); return }
        guard FoldFrames.stage(window) else { answer(["error": "the window would have shown"]); return }
        // As layershot's: the Mac's Reduce Motion as this run should see it,
        // and Low Power Mode, kept afterwards.
        if request.keys.contains("reduceMotion") { Motion.testReduceMotion = request["reduceMotion"] as? Bool }
        if request.keys.contains("lowPower") { Motion.testLowPower = request["lowPower"] as? Bool }
        if let instant = request["instant"] as? Bool { browser.prefs.instantMotion = instant }
        let kind = request["host"] as? String ?? "FindHost"
        let acts = (request["acts"] as? [[Any]] ?? []).compactMap { act -> (Double, String)? in
            guard act.count == 2, let at = act[0] as? Double, let what = act[1] as? String else { return nil }
            return (at, what)
        }
        let span = request["span"] as? Double ?? 0.8
        let picture = request["picture"] as? [String: Any]
        // Half a second for the page and the column to draw where they are.
        DispatchQueue.main.asyncAfter(deadline: .now() + (request["settle"] as? Double ?? 0.5)) {
            guard picture != nil, let web = browser.active?.built else { return follow(nil) }
            web.takeSnapshot(with: nil) { image, _ in
                MainActor.assumeIsolated {
                    guard let image else { answer(["error": "no picture of the page"]); return }
                    let cover = NSImageView(frame: web.frame)
                    cover.image = image
                    cover.imageScaling = .scaleAxesIndependently
                    web.superview?.addSubview(cover, positioned: .above, relativeTo: web)
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { follow(cover) }
                }
            }
        }
        func follow(_ cover: NSView?) {
            var frames: [[String: Any]] = []
            var saved: String?
            let ticker = Ticker()
            let link = (NSScreen.main ?? NSScreen.screens[0]).displayLink(target: ticker, selector: #selector(Ticker.step(_:)))
            let started = CACurrentMediaTime()
            ticker.tick = { _ in
                let now = (CACurrentMediaTime() - started) * 1000
                var frame = look(for: kind, in: root, browser)
                frame["t"] = (now * 10).rounded() / 10
                if saved == nil, let picture, let at = picture["at"] as? Double, now >= at, let path = picture["path"] as? String {
                    saved = path
                    frame["pictured"] = save(top, box: picture["box"] as? [Double], scale: window.backingScaleFactor, to: path)
                }
                frames.append(frame)
            }
            link.add(to: .main, forMode: .common)
            for (at, what) in acts {
                DispatchQueue.main.asyncAfter(deadline: .now() + at / 1000) { act(what, browser, window) }
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + span) {
                link.invalidate()
                cover?.removeFromSuperview()
                answer(["frames": frames])
            }
        }
    }

    private static func act(_ what: String, _ browser: Browser, _ window: NSWindow) {
        func press(_ code: UInt16, _ chars: String, _ flags: NSEvent.ModifierFlags = []) {
            for type in [NSEvent.EventType.keyDown, .keyUp] {
                guard let event = NSEvent.keyEvent(
                    with: type, location: .zero, modifierFlags: flags, timestamp: ProcessInfo.processInfo.systemUptime,
                    windowNumber: window.windowNumber, context: nil, characters: chars, charactersIgnoringModifiers: chars,
                    isARepeat: false, keyCode: code) else { continue }
                NSApp.postEvent(event, atStart: false)
            }
        }
        let parts = what.split(separator: ":", maxSplits: 1).map(String.init)
        let spot = CGRect(x: 300, y: 200, width: 280, height: 32)
        switch parts[0] {
        case "find": press(3, "f", .command)
        case "esc": press(53, "\u{1b}")
        case "type": for letter in parts.last ?? "" { press(0, String(letter)) }
        case "offer": browser.testOffer(on: browser.activeID, site: "example.com", age: 1)
        case "drop": browser.testOffer(on: nil)
        // Never Apple's own helper: only with the stand-in in its place
        // (Bench "appleoffer", "asks").
        case "pair": if let tab = browser.activeID, browser.applePasswords.standIn != nil { browser.beginApplePairing(on: tab, at: spot) }
        case "cancel": browser.endApplePairing(paired: false)
        case "resize":
            var frame = window.frame
            frame.size.width += CGFloat(Double(parts.last ?? "") ?? 0)
            window.setFrame(frame, display: true)
        default: break
        }
    }

    private static func look(for kind: String, in root: NSView, _ browser: Browser) -> [String: Any] {
        func find(_ view: NSView) -> [NSView] {
            (String(describing: type(of: view)) == kind ? [view] : []) + view.subviews.flatMap(find)
        }
        let hosts = find(root)
        let responder = root.window?.firstResponder as? NSView
        let page = browser.active?.built
        var out: [String: Any] = [
            "hosts": hosts.count, "finding": browser.finding, "needle": browser.needle,
            "keys": responder.map { held in
                held === page ? "page" : hosts.contains { held.isDescendant(of: $0) } ? "bar" : String(describing: type(of: held))
            } ?? "window",
        ]
        guard let host = hosts.last, let layer = host.layer else { return out }
        func round(_ x: CGFloat) -> Double { (Double(x) * 100).rounded() / 100 }
        if let now = layer.presentation(), let whole = root.layer?.presentation() {
            out["offset"] = round(now.value(forKeyPath: "transform.translation.y") as? CGFloat ?? 0)
            out["opacity"] = round(CGFloat(now.opacity))
            // Where that is in the window, from its top left.
            let place = now.convert(now.bounds, to: whole)
            out["place"] = [round(place.minX), round(whole.bounds.height - place.maxY), round(place.width), round(place.height)]
        }
        out["hidden"] = host.isHidden
        out["unheard"] = host.isAccessibilityHidden()
        // A press where the find bar's ✕ is, or on what hangs from a box.
        let at = ["AccountHost": NSPoint(x: 60, y: 170), "PairingHost": NSPoint(x: 340, y: 256)][kind]
            ?? NSPoint(x: host.bounds.maxX - 32, y: 32)
        let hit = root.hitTest(root.convert(host.convert(at, to: nil), from: nil))
        out["press"] = hit.map { $0 === host || $0.isDescendant(of: host) ? "bar" : String(describing: type(of: $0)) } ?? ""
        func fields(_ view: NSView) -> [NSTextField] { ((view as? NSTextField).map { [$0] } ?? []) + view.subviews.flatMap(fields) }
        out["field"] = fields(host).first?.stringValue ?? ""
        return out
    }

    /// The window as Core Animation shows it this moment, moves half way
    /// included, cut to `box` from its top left.
    private static func save(_ top: CALayer, box: [Double]?, scale: CGFloat, to path: String) -> Bool {
        let whole = top.bounds
        let box = box.flatMap { $0.count == 4 ? CGRect(x: $0[0], y: $0[1], width: $0[2], height: $0[3]) : nil } ?? whole
        guard let shown = top.presentation(), let space = CGColorSpace(name: CGColorSpace.sRGB),
              let ctx = CGContext(data: nil, width: Int(box.width * scale), height: Int(box.height * scale), bitsPerComponent: 8,
                                  bytesPerRow: 0, space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { return false }
        ctx.scaleBy(x: scale, y: scale)
        ctx.translateBy(x: -box.minX, y: -(whole.height - box.maxY))
        shown.render(in: ctx)
        guard let image = ctx.makeImage(),
              let data = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]) else { return false }
        return (try? data.write(to: URL(fileURLWithPath: path))) != nil
    }
}
