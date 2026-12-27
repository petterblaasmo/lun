import Foundation

/// The Mac as a test world has it, for DefaultForAWeek: which app opens web
/// links, which browsers are installed, what the person answers macOS and
/// what time it is are all made up. The bench tells it ("week",
/// Tests/default_week.py), and so do the unit tests. Never the real Mac's
/// default browser, read or asked for.
@MainActor
final class DefaultBrowserStandIn: DefaultBrowserMac {
    typealias Handler = DefaultForAWeek.Handler

    static let lun = Handler(id: Store.ownIdentifier, path: Bundle.main.bundleURL.path, name: "Lun")

    /// Nobody's told it: a Mac that says nothing of its default browser.
    var opens: Handler?
    var installed: [Handler] = []
    /// What the person answers macOS's dialog: yes, no, or nothing yet
    /// (nil), until `answer`.
    var agrees: Bool? = false
    /// Every app macOS was asked to open links with, in order.
    private(set) var asked: [URL] = []
    private var dialog: (url: URL, done: @MainActor () -> Void)?

    /// The time, where a test sets it; the Mac's own otherwise.
    private(set) var clock: Date?
    private var later: [(at: Date, work: @MainActor () -> Void)] = []

    init(clock: Date? = nil) { self.clock = clock }

    /// A Mac with `handler` as its default browser.
    func had(_ handler: Handler) {
        opens = handler
        installed = [handler]
    }

    var now: Date { clock ?? Date() }

    func opener() -> Handler? { opens }

    func find(_ handler: Handler) -> URL? {
        installed.first { $0.id == handler.id }.map { URL(fileURLWithPath: $0.path) }
    }

    func hand(to url: URL, _ done: @escaping @MainActor () -> Void) {
        asked.append(url)
        dialog = (url, done)
        if let agrees { answer(agrees) }
    }

    func answer(_ yes: Bool) {
        guard let (url, done) = dialog else { return }
        dialog = nil
        if yes { opens = ([Self.lun] + installed).first { $0.path == url.path } ?? opens }
        done()
    }

    func after(_ delay: TimeInterval, _ work: @escaping @MainActor () -> Void) {
        guard clock != nil else {
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) { MainActor.assumeIsolated { work() } }
            return
        }
        later.append((now.addingTimeInterval(delay), work))
    }

    /// The clock moved on, and what waited for a time on the way done at it.
    func pass(_ time: TimeInterval) {
        let end = now.addingTimeInterval(time)
        while let next = later.indices.filter({ later[$0].at <= end }).min(by: { later[$0].at < later[$1].at }) {
            let due = later.remove(at: next)
            clock = max(now, due.at)
            due.work()
        }
        clock = end
    }
}
