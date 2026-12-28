import Foundation

// A dev server on this Mac that isn't answering is, as often as not, one
// being restarted: you stopped it to change its config, it crashed on a
// syntax error and its watcher is bringing it back, or you haven't started
// it yet. Lun said "127.0.0.1 refused the connection" and left you to
// reload once it was up.
//
// So a page of a site in Developer Mode (DevMode.swift) on this Mac that
// failed because nothing took the connection says it is waiting for its
// server instead, asks the server each second whether it is there, and
// loads the page by itself the moment it answers — with anything at all,
// an error included: the page's own answer is then what you see. It stops
// at the first page that arrives, or as you go somewhere else. Only a page
// that failed before it arrived, and only a plain visit: as with DNSRetry,
// nothing that would send a form again.

/// What decides, with nothing of a tab or WebKit in it, for the tests.
enum DevServerWaitPolicy {
    /// What the page says while it waits (Trouble says it in its own words).
    static let waiting = "Waiting for the dev server to answer…"

    /// How long between asks, and how long one may take.
    static let every: TimeInterval = 1
    static let patience: TimeInterval = 2

    /// The failures of a server not there or not taking visits: refused,
    /// cut off, or no answer.
    static let codes: Set<Int> = [NSURLErrorCannotConnectToHost, NSURLErrorNetworkConnectionLost, NSURLErrorTimedOut]

    /// Whether a page at `url` that failed with `code` waits for its server:
    /// a site on this Mac, in Developer Mode, and a plain visit.
    @MainActor
    static func waits(_ code: Int, _ url: URL, devMode: Bool, method: String?, form: Bool) -> Bool {
        guard codes.contains(code), devMode, let host = DevMode.host(of: url), DevMode.isLocal(host) else { return false }
        let method = (method ?? "GET").uppercased()
        return (method == "GET" || method == "HEAD") && !form
    }
}

/// A tab's wait for its dev server. One per tab, made when first needed.
@MainActor
final class DevServerWait {
    private weak var tab: Tab?
    /// The page waited for.
    private(set) var url: URL?
    /// Asks made of its server this wait (the bench reads it).
    private(set) var asks = 0
    private var task: Task<Void, Never>?
    /// The last page the tab's own frame was let go to, and how.
    private var asked: (url: URL, method: String?, form: Bool)?

    /// Whether the server answers; how the page is loaded once it does. The
    /// tests put their own in.
    var answers: @Sendable (URL) async -> Bool = { await DevServerWait.answers($0) }
    var load: (Tab) -> Void = { $0.reload(byHand: false) }

    init(tab: Tab) { self.tab = tab }

    var waiting: Bool { task != nil }

    /// A page the tab's frame is going to (Browser's policy answer).
    func going(to url: URL, method: String?, form: Bool) {
        asked = (url, method, form)
        if let waited = self.url, waited.absoluteString != url.absoluteString { stop() }
    }

    /// Whether the page at `url`, failed with `code`, waits here.
    func takes(_ code: Int, _ url: URL, devMode: Bool) -> Bool {
        let ask = asked.flatMap { $0.url.absoluteString == url.absoluteString ? $0 : nil }
        return DevServerWaitPolicy.waits(code, url, devMode: devMode, method: ask?.method, form: ask?.form ?? false)
    }

    /// The page at `url` failed with its server not there: waits for it,
    /// and says so.
    func failed(_ url: URL) -> String {
        if self.url?.absoluteString != url.absoluteString { asks = 0 }
        stop()
        self.url = url
        task = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: UInt64(DevServerWaitPolicy.every * 1_000_000_000))
                guard !Task.isCancelled, let self, let answers = self.still(url) else { return }
                self.asks += 1
                let there = await answers(url)
                guard !Task.isCancelled, self.still(url) != nil, let tab = self.tab else { return }
                if there {
                    // Ended before loading: a load that fails again starts
                    // a wait of its own (Browser.fail).
                    self.task = nil
                    self.load(tab)
                    return
                }
            }
        }
        return DevServerWaitPolicy.waiting
    }

    /// Nothing more to wait for: a page came, or the tab went elsewhere.
    func stop() {
        task?.cancel()
        task = nil
        url = nil
    }

    /// How to ask, while the tab still shows this wait for `url`.
    private func still(_ url: URL) -> (@Sendable (URL) async -> Bool)? {
        guard let tab, tab.failure == DevServerWaitPolicy.waiting,
              tab.failedAt?.absoluteString == url.absoluteString
        else {
            stop()
            return nil
        }
        return answers
    }

    // MARK: asking

    /// A session of its own: nothing kept, no cookies sent, no proxy (the
    /// server is on this Mac).
    private static let session: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.connectionProxyDictionary = [:]
        configuration.httpCookieStorage = nil
        configuration.urlCache = nil
        configuration.timeoutIntervalForRequest = DevServerWaitPolicy.patience
        return URLSession(configuration: configuration)
    }()

    /// Whether anything answers at `url`, whatever it says: HEAD, as a
    /// server may well refuse it and still be up.
    nonisolated static func answers(_ url: URL) async -> Bool {
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData,
                                 timeoutInterval: DevServerWaitPolicy.patience)
        request.httpMethod = "HEAD"
        guard let (_, response) = try? await session.data(for: request, delegate: Stay()) else { return false }
        return response is HTTPURLResponse
    }

    /// A redirect is an answer, and not followed: a site behind a sign-in
    /// sends its visitors to a server elsewhere, which this session would
    /// have asked around the proxy.
    private final class Stay: NSObject, URLSessionTaskDelegate {
        func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                        newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
            completionHandler(nil)
        }
    }
}
