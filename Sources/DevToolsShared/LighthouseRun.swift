import AppKit
import WebKit

// A Lighthouse run on the tab, and the audits worked out from what it read.
//
// Navigation loads the page again from a blank one, as Lighthouse does: the
// load observer goes in for that load only (PageObserver.source), the
// page is photographed small every tenth of a second for the Speed Index,
// and once it has settled the metrics are read, then the page itself.
// Snapshot reads the page as it is. Mobile scores against Lighthouse's
// mobile curves and, unless the device toolbar is already up, shows the
// page at Lighthouse's phone size for the run.
//
// The only request of its own is robots.txt, for the SEO audits: an
// ephemeral session through Search's proxy, with no cookies, no credentials
// and no cache, only for an http(s) page.

@MainActor
final class LighthouseModel: ObservableObject {
    weak var session: DevToolsSession?

    @Published var mode = LighthouseMode.navigation { didSet { save() } }
    @Published var form = LighthouseFormFactor.desktop { didSet { save() } }
    @Published var categories = Set(LighthouseCategory.allCases) { didSet { save() } }
    @Published private(set) var running = false
    @Published private(set) var stage = ""
    @Published var report: LighthouseReport?
    @Published var notice: String?

    private var observing = false
    private var task: Task<Void, Never>?
    static let key = "lighthouse"
    private var restoring = false

    func restore() {
        guard let kept = session?.setting(Self.key) as? [String: Any] else { return }
        restoring = true
        defer { restoring = false }
        mode = (kept["mode"] as? String).flatMap(LighthouseMode.init) ?? .navigation
        form = (kept["form"] as? String).flatMap(LighthouseFormFactor.init) ?? .desktop
        let chosen = Set(((kept["categories"] as? [String]) ?? []).compactMap(LighthouseCategory.init))
        if !chosen.isEmpty { categories = chosen }
    }

    private func save() {
        guard !restoring else { return }
        session?.keep(["mode": mode.rawValue, "form": form.rawValue,
                       "categories": LighthouseCategory.allCases.filter(categories.contains).map(\.rawValue)], Self.key)
    }

    func scripts() -> [WKUserScript] {
        guard observing, let session else { return [] }
        return [WKUserScript(source: PageObserver.source, injectionTime: .atDocumentStart, forMainFrameOnly: true, in: session.world)]
    }

    func run() {
        guard let session, !running, !categories.isEmpty else { return }
        running = true
        notice = nil
        task = Task { [weak self] in
            guard let self else { return }
            let report = await self.audit(in: session)
            self.finish(session)
            if let report { self.report = report } else if !Task.isCancelled { self.notice = "The page couldn't be audited" }
            self.running = false
            self.stage = ""
        }
    }

    func cancel() {
        task?.cancel()
        task = nil
        if let session { finish(session) }
        running = false
    }

    private var lent = false

    private func finish(_ session: DevToolsSession) {
        if observing {
            observing = false
            session.rearm()
        }
        if lent {
            lent = false
            session.device.on = false
        }
    }

    // MARK: the run

    private func audit(in session: DevToolsSession) async -> LighthouseReport? {
        guard let web = session.web, let url = web.url else { return nil }
        let started = Date()
        let mode = self.mode, form = self.form
        var metrics: [String: Any]?
        var frames: [SpeedIndex.Frame] = []
        if mode == .navigation {
            if form == .mobile, !session.device.on {
                session.device.device = "Moto G Power"
                session.device.landscape = false
                session.device.on = true
                lent = true
            }
            stage = "Loading the page"
            web.load(URLRequest(url: URL(string: "about:blank")!))
            await session.settle(timeout: 5, quiet: 0.2)
            observing = true
            session.rearm()
            session.response = nil
            let loadStart = Date()
            web.load(URLRequest(url: url))
            let film = Task { await Self.film(web, from: loadStart) }
            await session.settle(timeout: 45, quiet: 1.5)
            guard !Task.isCancelled else { film.cancel(); return nil }
            stage = "Measuring"
            metrics = await session.call(LighthouseScripts.metrics) as? [String: Any]
            film.cancel()
            frames = await film.value
            observing = false
            session.rearm()
        }
        guard !Task.isCancelled else { return nil }
        stage = "Auditing"
        guard let page = await session.call(LighthouseScripts.collect) as? [String: Any] else { return nil }
        var robots: Robots?
        if categories.contains(.seo), let address = page["url"] as? String, let here = URL(string: address),
           ["http", "https"].contains(here.scheme ?? "") {
            stage = "Reading robots.txt"
            let host = session.plugin?.host
            if let fetcher = host?.ephemeralSession?(for: web) ?? host?.ephemeralSession() { robots = await Robots.fetch(for: here, with: fetcher) }
        }
        guard !Task.isCancelled else { return nil }
        let input = LighthouseInput(mode: mode, form: form, page: page, metrics: metrics,
                                    speedIndex: SpeedIndex.index(frames), response: session.response, robots: robots)
        var report = LighthouseAudits.report(input, categories: LighthouseCategory.allCases.filter(categories.contains))
        report.duration = Date().timeIntervalSince(started) * 1000
        return report
    }

    /// The page, small, every tenth of a second until cancelled. Frames
    /// with nothing painted yet still count: they are the blank start.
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
        // Only a run with real pictures of the page counts.
        return frames.count > 2 ? frames : []
    }

    // MARK: saving

    func saveReport() {
        guard let report, let data = LighthouseJSON.data(report) else { return }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.json]
        let host = URL(string: report.url)?.host() ?? "page"
        panel.nameFieldStringValue = "\(host)-\(report.fetched.formatted(.iso8601.year().month().day())).json"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do { try data.write(to: url, options: .atomic) } catch { notice = "Couldn't save: \(error.localizedDescription)" }
    }
}

extension DevToolsSession {
    /// Until the tab has loaded what it was loading and gone quiet: up to
    /// `timeout` seconds, then `quiet` more.
    func settle(timeout: TimeInterval, quiet: TimeInterval = 0.5) async {
        guard let web else { return }
        let start = Date()
        var seen = web.isLoading
        while Date().timeIntervalSince(start) < timeout, !Task.isCancelled {
            try? await Task.sleep(nanoseconds: 50_000_000)
            if web.isLoading { seen = true; continue }
            if seen || Date().timeIntervalSince(start) > 1 { break }
        }
        try? await Task.sleep(nanoseconds: UInt64(quiet * 1_000_000_000))
    }
}
