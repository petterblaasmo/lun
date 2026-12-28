#if BENCH
import AppKit

/// The bench's `pagewatch`, test runs only (Tests/page_watch.py): a part
/// picked, looked at and stopped as a hand and the clock would, with nothing
/// on a screen and no notification posted.
@MainActor
enum PageWatchBench {
    static func run(_ request: [String: Any], in browser: Browser, _ answer: @escaping ([String: Any]) -> Void) {
        guard Store.testing else { answer(["error": "pagewatch only works on a --test run"]); return }
        let watches = PageWatches.shared
        let watch = (request["n"] as? Int).flatMap { watches.all.indices.contains($0) ? watches.all[$0] : nil } ?? watches.all.last
        switch request["action"] as? String ?? "state" {
        case "state": answer(state(of: browser))
        // View › Watch Part of This Page…, and a click on what `selector` finds.
        case "pick":
            guard let web = browser.active?.built, let selector = request["selector"] as? String else { answer(["error": "no page"]); return }
            WatchPicker.start(in: browser)
            Task {
                for _ in 0..<40 {
                    try? await Task.sleep(for: .milliseconds(50))
                    let up = await withCheckedContinuation { done in
                        web.evaluateInSearch("!!window.__lunPicker") { done.resume(returning: $0 as? Bool == true) }
                    }
                    if up { break }
                }
                web.callInSearch("""
                    if (!window.__lunPicker) return false;
                    window.__lunPicked = document.querySelector(selector);
                    if (inner) window.__lunPicked = window.__lunPicked.shadowRoot.querySelector(inner);
                    window.__lunPicker.stop('picked');
                    return true;
                    """, arguments: ["selector": selector, "inner": request["inner"] as? String ?? ""]) { up in
                    answer(["picking": up as? Bool == true])
                }
            }
        case "look":
            guard let watch else { answer(["error": "nothing is watched"]); return }
            watches.look(at: watch.id) { found in
                var out = state(of: browser)
                switch found {
                case .said(let words): out["found"] = words
                case .missing(let door): out["found"] = door ? "a door" : "missing"
                case .failed: out["found"] = "failed"
                case nil: out["found"] = "busy"
                }
                answer(out)
            }
        case "age": watches.age(request["seconds"] as? Double ?? 0); answer(state(of: browser))
        case "power":
            Motion.testLowPower = request["low"] as? Bool ?? false
            NotificationCenter.default.post(name: .NSProcessInfoPowerStateDidChange, object: nil)
            answer(state(of: browser))
        case "stop": if let watch { watches.remove(watch.id) }; answer(state(of: browser))
        case "stopall": watches.removeAll(); answer(state(of: browser))
        case "open": if let watch { watches.open(watch) }; answer(state(of: browser))
        default: answer(["error": "pagewatch takes state, pick, look, age, power, stop, stopall or open"])
        }
    }

    private static func state(of browser: Browser) -> [String: Any] {
        let watches = PageWatches.shared
        return ["watches": watches.all.map { watch -> [String: Any] in
            ["address": watch.address.absoluteString, "path": watch.path, "said": watch.said, "signedIn": watch.signedIn,
             "state": watch.state, "misses": watch.misses, "failures": watch.failures, "told": watch.told]
        }, "looking": watches.looking != nil, "next": watches.planned?.timeIntervalSinceNow ?? -1,
        "can": WatchPicker.can(browser.active), "announced": browser.announcement ?? "", "asked": Dialogs.askedInTest,
        "house": PageRoom.headless.window?.contentView?.subviews.count ?? 0,
        "tabs": browser.tabs.map { $0.address?.absoluteString ?? "" }, "front": browser.active?.address?.absoluteString ?? ""]
    }
}
#endif
