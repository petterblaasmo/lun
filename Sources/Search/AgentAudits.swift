import AppKit
import WebKit

// Lighthouse, a page's load metrics and its CSS coverage, for a coding
// agent's headless page: the developer tools packages' Lighthouse (its
// audits, scoring and scripts are shared, Sources/AuditShared) run by Lun
// itself, so an agent needs no package. The scripts run in a world of their
// own, never the page's, and only read.
//
// A navigation run loads the page again from a blank one, with the load
// observer (PageObserver) in for that load only (Tab.arm asks `scripts`),
// photographs it small every tenth of a second for the Speed Index, and
// reads the metrics once it has settled, then the page itself. A snapshot
// reads the page as it is. Mobile lays the page out at Lighthouse's phone
// size for the run. robots.txt, for the SEO audits, is the only request of
// its own: an ephemeral session through your proxy, with no cookies, no
// credentials and no cache.

@MainActor
enum AgentAudits {
    /// The audits' world: their own, apart from the page's and Lun's.
    static let world = WKContentWorld.world(name: "lun-agent-audit")

    /// Tabs whose next document gets the load observer.
    private static var observing = Set<Tab.ID>()

    /// What Tab.arm adds to a tab's next document for a run.
    static func scripts(for tab: Tab) -> [WKUserScript] {
        guard observing.contains(tab.id) else { return [] }
        return [WKUserScript(source: PageObserver.source, injectionTime: .atDocumentStart, forMainFrameOnly: true, in: world)]
    }

    /// A Lighthouse run on the tab's page. `response` gives the main
    /// document's answer as the page's inspector recorded it.
    static func lighthouse(_ tab: Tab, categories: [LighthouseCategory], mode: LighthouseMode, form: LighthouseFormFactor,
                           response: @escaping (URL) async -> HTTPURLResponse?) async -> LighthouseReport? {
        let web = tab.web
        guard let url = web.url, ["http", "https"].contains(url.scheme ?? "") else { return nil }
        let started = Date()
        let size = web.frame.size
        if form == .mobile { web.setFrameSize(form.size) }
        defer {
            if form == .mobile { web.setFrameSize(size) }
            if observing.remove(tab.id) != nil { tab.rearm() }
        }
        var metrics: [String: Any]?
        var frames: [SpeedIndex.Frame] = []
        if mode == .navigation {
            web.load(URLRequest(url: URL(string: "about:blank")!))
            await settle(web, timeout: 5, quiet: 0.2)
            observing.insert(tab.id)
            tab.rearm()
            let loadStart = Date()
            web.load(URLRequest(url: url))
            let film = Task { await Self.film(web, from: loadStart) }
            await settle(web, timeout: 45, quiet: 1.5)
            metrics = await call(web, LighthouseScripts.metrics) as? [String: Any]
            film.cancel()
            frames = await film.value
            observing.remove(tab.id)
            tab.rearm()
        }
        guard let page = await call(web, LighthouseScripts.collect) as? [String: Any] else { return nil }
        var robots: Robots?
        if categories.contains(.seo), let address = page["url"] as? String, let here = URL(string: address),
           ["http", "https"].contains(here.scheme ?? "") {
            robots = await Robots.fetch(for: here, with: session(route: BrowserProxy.shared.route(of: tab.store)))
        }
        let answered = await response(web.url ?? url)
        let input = LighthouseInput(mode: mode, form: form, page: page, metrics: metrics,
                                    speedIndex: SpeedIndex.index(frames), response: answered, robots: robots)
        return LighthouseAudits.report(input, categories: categories, since: started)
    }

    /// The report as an agent reads it: each category's score out of 100,
    /// the load metrics, and every audit that didn't pass, with up to five
    /// of the things it found.
    static func summary(_ report: LighthouseReport) -> [String: Any] {
        var scores: [String: Any] = [:]
        for category in report.categories {
            if let score = report.score(category) {
                scores[category.rawValue] = Int((score * 100).rounded())
            } else {
                let fraction = report.fraction(category)
                scores[category.rawValue] = "\(fraction.passed)/\(fraction.total) passed"
            }
        }
        var metrics: [String: Any] = [:]
        for metric in LighthouseMetric.allCases {
            guard let audit = report.audits[metric.rawValue], let shown = audit.displayValue else { continue }
            metrics[metric.rawValue] = shown
        }
        var failing: [[String: Any]] = []
        for category in report.categories {
            for audit in report.audits(in: category) where audit.scored && !audit.passed {
                var out: [String: Any] = ["id": audit.id, "category": category.rawValue, "title": audit.title]
                if let score = audit.score { out["score"] = Int((score * 100).rounded()) }
                if let shown = audit.displayValue { out["value"] = shown }
                if let why = audit.explanation { out["explanation"] = why }
                let items = audit.items.prefix(5).map(Self.item).filter { !$0.isEmpty }
                if !items.isEmpty { out["items"] = items }
                if audit.items.count > 5 { out["more"] = audit.items.count - 5 }
                failing.append(out)
            }
        }
        var out: [String: Any] = ["url": report.url, "mode": report.mode.rawValue, "form_factor": report.form.rawValue,
                                  "scores": scores, "failing": failing, "ms": Int(report.duration)]
        if !metrics.isEmpty { out["metrics"] = metrics }
        if !report.warnings.isEmpty { out["warnings"] = report.warnings }
        return out
    }

    private static func item(_ item: LighthouseItem) -> [String: Any] {
        var out: [String: Any] = [:]
        if let node = item.node {
            if !node.selector.isEmpty { out["selector"] = node.selector }
            if !node.snippet.isEmpty { out["snippet"] = String(node.snippet.prefix(300)) }
            if !node.label.isEmpty { out["label"] = String(node.label.prefix(200)) }
        }
        if let url = item.url { out["url"] = String(url.prefix(500)) }
        if let text = item.text { out["text"] = String(text.prefix(300)) }
        if let bytes = item.bytes { out["bytes"] = Int(bytes) }
        if let ms = item.ms { out["ms"] = Int(ms) }
        return out
    }

    /// The page's own load timing, as its Performance timeline has it.
    static let pageMetrics = """
        const navigation = performance.getEntriesByType("navigation")[0];
        const paints = Object.fromEntries(performance.getEntriesByType("paint").map((entry) => [entry.name, entry.startTime]));
        let lcp = null;
        if (PerformanceObserver.supportedEntryTypes?.includes("largest-contentful-paint")) {
            lcp = await new Promise((resolve) => {
                let last = null;
                const observer = new PerformanceObserver((list) => { const all = list.getEntries(); if (all.length) last = all[all.length - 1]; });
                observer.observe({type: "largest-contentful-paint", buffered: true});
                setTimeout(() => { observer.disconnect(); resolve(last ? last.startTime : null); }, 50);
            });
        }
        const round = (value) => value == null || !Number.isFinite(value) ? null : Math.round(value);
        return {
            ttfb: round(navigation?.responseStart), domContentLoaded: round(navigation?.domContentLoadedEventEnd),
            load: round(navigation?.loadEventEnd), fcp: round(paints["first-contentful-paint"]), lcp: round(lcp),
            transferSize: navigation?.transferSize ?? null, resources: performance.getEntriesByType("resource").length,
        };
        """

    /// What of the page's same-origin stylesheets matches something in the
    /// document now: a rule counts as used when its selector, without its
    /// states (:hover and the like), finds an element. WebKit has no rule
    /// usage tracking, so this is close to Chrome's answer, not the same.
    static let cssCoverage = """
        const states = /::?(hover|focus|focus-within|focus-visible|active|visited|link|target|checked|disabled|enabled|invalid|valid|placeholder-shown|before|after|first-line|first-letter|selection|placeholder|marker|backdrop|file-selector-button|-webkit-[a-z-]+)(\\([^)]*\\))?/g;
        const rows = [];
        const matches = (selector) => {
            const plain = selector.replace(states, "").trim();
            if (!plain) return true;
            try { return document.querySelector(plain) != null; } catch { return true; }
        };
        const walk = (rules) => {
            let total = 0, unused = 0;
            for (const rule of rules) {
                const size = rule.cssText.length;
                if (rule.selectorText != null) {
                    total += size;
                    if (!rule.selectorText.split(",").some(matches)) unused += size;
                } else if (rule.cssRules) {
                    const inner = walk(rule.cssRules);
                    total += inner.total;
                    unused += inner.unused;
                } else {
                    total += size;
                }
            }
            return {total, unused};
        };
        for (const sheet of Array.from(document.styleSheets).slice(0, 200)) {
            let rules;
            try { rules = sheet.cssRules; } catch { rows.push({url: sheet.href ?? "(inline)", type: "css", unreadable: true}); continue; }
            const counted = walk(rules);
            const url = sheet.href ?? location.href + " (inline)";
            const row = rows.find((item) => item.url === url && !item.unreadable);
            if (row) { row.total += counted.total; row.unused += counted.unused; }
            else rows.push({url, type: "css", total: counted.total, unused: counted.unused});
        }
        return rows;
        """

    /// Images that didn't load (complete, nothing decoded, and decode()
    /// refuses: an SVG with no size of its own decodes fine), and, when the
    /// page is wider than its window, the outermost elements reaching past
    /// its right side that no box of theirs clips. `hidden` when the page
    /// itself clips the overflow: cut off, not scrolled to.
    static let pageProblems = #"""
        const selector = (el) => {
            const parts = [];
            let current = el;
            while (current && current.nodeType === 1 && parts.length < 4) {
                let part = current.localName;
                if (current.id) { parts.unshift(part + "#" + current.id); break; }
                const parent = current.parentElement;
                if (parent) {
                    const same = Array.from(parent.children).filter((child) => child.localName === current.localName);
                    if (same.length > 1) part += ":nth-of-type(" + (same.indexOf(current) + 1) + ")";
                }
                parts.unshift(part);
                current = parent;
            }
            return parts.join(" > ");
        };
        const snippet = (el) => {
            const html = el.outerHTML || "";
            const close = html.indexOf(">");
            const open = close >= 0 ? html.slice(0, close + 1) : html;
            return open.length > 200 ? open.slice(0, 196) + "…\">" : open;
        };
        const brokenImages = [];
        for (const img of Array.from(document.images).slice(0, 2000)) {
            const src = img.currentSrc || img.src;
            if (!src || !img.complete || img.naturalWidth > 0) continue;
            if (!(await img.decode().then(() => false, () => true))) continue;
            brokenImages.push({src: src.slice(0, 500), selector: selector(img), alt: img.getAttribute("alt")});
            if (brokenImages.length >= 20) break;
        }
        const root = document.documentElement;
        const viewportWidth = root.clientWidth;
        const pageWidth = Math.max(root.scrollWidth, document.body ? document.body.scrollWidth : 0);
        let overflow = null;
        if (document.body && pageWidth > viewportWidth + 1) {
            const clipped = (el) => {
                for (let box = el.parentElement; box && box !== document.body && box !== root; box = box.parentElement)
                    if (getComputedStyle(box).overflowX !== "visible") return true;
                return false;
            };
            const found = [];
            const all = document.body.getElementsByTagName("*");
            for (let index = 0; index < all.length && index < 20000 && found.length < 10; index++) {
                const el = all[index];
                const box = el.getBoundingClientRect();
                if (!box.width || !box.height || box.right + scrollX <= viewportWidth + 1) continue;
                if (found.some((item) => item.el.contains(el)) || clipped(el)) continue;
                found.push({el, right: Math.round(box.right + scrollX), width: Math.round(box.width)});
            }
            const hides = (el) => ["hidden", "clip"].includes(getComputedStyle(el).overflowX);
            overflow = {pageWidth, viewportWidth, hidden: hides(root) || hides(document.body),
                        elements: found.map(({el, right, width}) => ({selector: selector(el), snippet: snippet(el), right, width}))};
        }
        return {brokenImages, overflow};
        """#

    static func call(_ web: WKWebView, _ body: String) async -> Any? {
        try? await web.callAsyncJavaScript(body, arguments: [:], in: nil, contentWorld: world)
    }

    /// Until the page has loaded what it was loading and gone quiet: up to
    /// `timeout` seconds, then `quiet` more.
    static func settle(_ web: WKWebView, timeout: TimeInterval, quiet: TimeInterval) async {
        let start = Date()
        var seen = web.isLoading
        while Date().timeIntervalSince(start) < timeout, !Task.isCancelled {
            try? await Task.sleep(nanoseconds: 50_000_000)
            if web.isLoading { seen = true; continue }
            if seen || Date().timeIntervalSince(start) > 1 { break }
        }
        try? await Task.sleep(nanoseconds: UInt64(quiet * 1_000_000_000))
    }

    /// The page, small, every tenth of a second until cancelled.
    private static func film(_ web: WKWebView, from start: Date) async -> [SpeedIndex.Frame] {
        var frames: [SpeedIndex.Frame] = []
        let blank = [[Int]](repeating: [Int](repeating: 0, count: 256), count: 3)
        frames.append(SpeedIndex.Frame(time: 0, histogram: blank))
        let configuration = WKSnapshotConfiguration()
        configuration.snapshotWidth = 160
        configuration.afterScreenUpdates = false
        while !Task.isCancelled, frames.count < 300 {
            let time = Date().timeIntervalSince(start) * 1000
            if let image = try? await web.takeSnapshot(configuration: configuration),
               let picture = image.cgImage(forProposedRect: nil, context: nil, hints: nil),
               let histogram = SpeedIndex.histogram(picture) {
                frames.append(SpeedIndex.Frame(time: time, histogram: histogram))
            }
            try? await Task.sleep(nanoseconds: 100_000_000)
        }
        return frames.count > 2 ? frames : []
    }

    /// robots.txt's session: ephemeral, the way the page's store goes.
    private static func session(route: String?) -> URLSession {
        ProxyNetwork.kept("agent-audits", route: route) {
            let configuration = URLSessionConfiguration.ephemeral
            configuration.httpCookieStorage = nil
            configuration.httpShouldSetCookies = false
            configuration.urlCache = nil
            configuration.urlCredentialStorage = nil
            configuration.timeoutIntervalForRequest = 10
            configuration.timeoutIntervalForResource = 60
            ProxyNetwork.stamp(configuration, route: route)
            return URLSession(configuration: configuration, delegate: DevToolsRedirects.shared, delegateQueue: nil)
        }
    }
}
