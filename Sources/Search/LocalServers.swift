import Foundation
import WebKit

// Reach Servers on This Mac (#1656, from driceroland/Search#2621): an https
// site that works with a server you run on this Mac reaches it. LangGraph
// Studio at smith.langchain.com talks to the dev server at
// http://127.0.0.1:2024; WebKit refuses that as mixed content, where Chrome
// and Firefox take loopback addresses as trustworthy, and Studio stopped at
// "Failed to initialize Studio".
//
// A switch on the site card, offered only for an https site in Developer
// Mode, never in a private tab, and only where WebKit has the private call
// that makes lun-local: secure (`available`); off for every site until
// turned on, kept by host as the card's other switches are. On a site with
// it on, a script in the page's own world, main frame only (`page`), sends
// the page's fetch, XMLHttpRequest and EventSource calls to http://localhost,
// 127.0.0.0/8 and [::1], any port, to lun-local: instead, which Lun answers
// itself (Handler): it asks the server, with no cookies sent or kept, and
// hands the answer on as it arrives, so a stream of server-sent events is
// still a stream. Only for the site's own top page, never a frame of
// another site in it; a redirect to any other server is refused; and CORS
// still holds: the server is asked first where a browser would ask (WebKit
// sends no preflight to a scheme of an app's), and the answer is refused
// unless the server allows the site.
//
// Turned on, it takes effect from the page's next load: the script goes in
// as a document starts, and the card says so. Until a site has it on, no
// tab carries the handler (`inUse`); a tab made before the first one has
// none, and the card says to open the page in a new tab. Turned off, the handler
// refuses at once, the page up now included.
//
// Not covered: WebSockets (ws:// from https is mixed content as well, and a
// scheme handler can't speak it), workers and service workers (their own
// globals, which no script of Lun's reaches), a site whose
// Content-Security-Policy connect-src leaves lun-local: out (WebKit refuses
// it before Lun is asked), and anything else on the page that loads from
// http on this Mac (an image, a form's action, sendBeacon). WebKit's own
// Local Network Access, with its question, should replace all of this once
// a shipping macOS has it.

@MainActor
enum LocalServers {
    nonisolated static let scheme = "lun-local"
    /// The settings key prefix the switch is kept under, by host.
    nonisolated static let prefix = "localservers."

    // MARK: - the switch

    static func chosen(_ host: String) -> Bool {
        Store.settings.bool(forKey: prefix + host)
    }

    /// Off keeps nothing, as Grounded's does. The first site turned on
    /// makes the scheme secure there and then, for the tabs made after it.
    static func set(_ on: Bool, for host: String) {
        if on {
            Store.settings.set(true, forKey: prefix + host)
            inUse = true
            register(Web.pool)
        } else {
            Store.settings.removeObject(forKey: prefix + host)
        }
    }

    /// Whether any site has the switch on, or had it this run. Until one
    /// does, nothing of this is put on the pool or a tab: every page view
    /// made with a scheme handler of its own was late to load as it woke,
    /// a cost on every tab of everyone for a switch few turn on.
    private(set) static var inUse: Bool = Store.settings.dictionaryRepresentation().keys.contains { $0.hasPrefix(prefix) }

    /// Whether a page view has the handler: one made before any site had
    /// the switch on hasn't, and gets none until its tab is opened anew.
    static func ready(_ web: WKWebView?) -> Bool {
        web?.configuration.urlSchemeHandler(forURLScheme: scheme) != nil
    }

    /// The host the card's switch is about, when the card offers it for the
    /// page at `url`: https, in Developer Mode, not private, and WebKit able
    /// to take lun-local: as secure.
    static func site(_ url: URL?, shy: Bool) -> String? {
        guard available, !shy, url?.scheme?.lowercased() == "https",
              DevMode.shared.isOn(url, shy: false), let host = DevMode.host(of: url) else { return nil }
        return host
    }

    /// Whether the page at `url` gets the script and is served.
    static func applies(_ url: URL?, shy: Bool) -> Bool {
        site(url, shy: shy).map(chosen) ?? false
    }

    // MARK: - WebKit

    private nonisolated static let secure = NSSelectorFromString("_registerURLSchemeAsSecure:")

    /// Whether WebKit has the private call: without it, a request to
    /// lun-local: from an https page is mixed content like the http it
    /// stands for, and the switch would do nothing. Asked of the class, so
    /// asking never makes Web.pool, whose making registers the scheme.
    static let available = WKProcessPool.instancesRespond(to: secure)

    private static var registered = false

    /// lun-local: as a secure scheme for every page process of `pool`, once
    /// a site has the switch on.
    static func register(_ pool: WKProcessPool) {
        guard available, inUse, !registered else { return }
        registered = true
        _ = pool.perform(secure, with: scheme)
    }

    /// On every web tab's configuration: a handler can only be put on before
    /// the view is made, and the switch is per site, not per tab. It
    /// answers nothing until a page whose switch is on asks. A view opened
    /// by a link has its opener's configuration, handler and all.
    static func attach(_ configuration: WKWebViewConfiguration) {
        guard available, inUse, configuration.urlSchemeHandler(forURLScheme: scheme) == nil else { return }
        configuration.setURLSchemeHandler(Handler.shared, forURLScheme: scheme)
    }

    // MARK: - the page's script

    /// http on this Mac to lun-local:, or null: a JavaScript function of one
    /// address, relative to the document's. Its own string so the unit tests
    /// run the very function the page gets.
    nonisolated static let swap = #"""
    function (input) {
      let url;
      try { url = new URL(String(input), document.baseURI); } catch (e) { return null; }
      if (url.protocol !== 'http:' || url.username || url.password) return null;
      const host = url.hostname;
      if (!(host === 'localhost' || host === '[::1]' || /^127\.\d{1,3}\.\d{1,3}\.\d{1,3}$/.test(host))) return null;
      return 'lun-local://' + url.host + url.pathname + url.search;
    }
    """#

    /// In the page's own world, ahead of its scripts: the page's own
    /// functions are the ones it calls. A Request keeps its method, headers,
    /// body and the rest; EventSource keeps being the class the page checks
    /// against.
    nonisolated static let page = """
    (() => {
      const swap = \(swap);
      const fetch0 = window.fetch;
      window.fetch = function fetch(input, init) {
        const to = swap(input instanceof Request ? input.url : input);
        if (to === null) return fetch0.apply(this, arguments);
        if (!(input instanceof Request)) return fetch0.call(this, to, init);
        const empty = /^(GET|HEAD)$/i.test(input.method);
        return (empty ? Promise.resolve(undefined) : input.clone().arrayBuffer()).then(body => fetch0.call(this, new Request(to, {
          method: input.method, headers: input.headers, body, mode: input.mode, credentials: input.credentials,
          cache: input.cache, redirect: input.redirect, referrerPolicy: input.referrerPolicy,
          integrity: input.integrity, keepalive: input.keepalive, signal: input.signal
        }), init));
      };
      const open0 = XMLHttpRequest.prototype.open;
      XMLHttpRequest.prototype.open = function open(method, url) {
        const to = swap(url);
        if (to === null) return open0.apply(this, arguments);
        const args = Array.prototype.slice.call(arguments);
        args[1] = to;
        return open0.apply(this, args);
      };
      const Source = window.EventSource;
      if (Source) {
        window.EventSource = class EventSource extends Source {
          constructor(url, init) {
            const to = swap(url);
            super(to === null ? url : to, init);
          }
        };
      }
    })();
    """

    // MARK: - what is served

    /// The server a lun-local: address stands for: http, on this Mac only.
    static func target(of url: URL) -> URL? {
        guard url.scheme?.lowercased() == scheme, url.user == nil, url.password == nil,
              var parts = URLComponents(url: url, resolvingAgainstBaseURL: false),
              let host = parts.host, isLoopback(host) else { return nil }
        parts.scheme = "http"
        parts.fragment = nil
        return parts.url
    }

    /// localhost, the loopback addresses written out (127.0.0.0/8) and
    /// [::1]: only names that can't mean another machine.
    static func isLoopback(_ host: String) -> Bool {
        Dialogs.isLoopback(host.lowercased())
    }

    /// The origin a page's address has, as an Origin header says it.
    static func origin(of url: URL?) -> String? {
        guard let url, let scheme = url.scheme, let host = url.host(percentEncoded: false), !host.isEmpty else { return nil }
        let named = host.contains(":") && !host.hasPrefix("[") ? "[\(host)]" : host
        return Browser.origin(scheme, named, url.port ?? 0)
    }

    /// The frame a request came from, as WebKit says it: whether it is the
    /// top one, and its origin.
    struct Frame: Equatable {
        let main: Bool
        let origin: String
    }

    /// Whether a request comes from the site's own top page: the frame,
    /// where WebKit says which it is; otherwise the Origin header WebKit
    /// puts on it, which no page can set. Either way the Origin a request
    /// carries has to be the page's.
    static func fromPage(_ page: URL, frame: Frame?, originHeader: String?) -> Bool {
        guard let mine = origin(of: page) else { return false }
        if let originHeader, originHeader.lowercased() != mine { return false }
        if let frame { return frame.main && frame.origin.lowercased() == mine }
        return originHeader != nil
    }

    /// A redirect is followed only to the same server: the same host and
    /// port, over http. Anything else could be a server elsewhere the page
    /// was never allowed to reach this way.
    static func follows(from: URL, to: URL?) -> Bool {
        guard let to, to.scheme?.lowercased() == "http", from.scheme?.lowercased() == "http",
              let a = from.host(percentEncoded: false)?.lowercased(), let b = to.host(percentEncoded: false)?.lowercased()
        else { return false }
        return a == b && (from.port ?? 80) == (to.port ?? 80)
    }

    // MARK: - CORS

    /// What a browser would ask the server before sending a request it
    /// can't send without asking: its method, and the headers of the page's
    /// own beyond the safelisted ones, lowercased and sorted.
    struct Preflight: Equatable {
        let method: String
        let headers: [String]
    }

    private static let simpleMethods: Set<String> = ["GET", "HEAD", "POST"]
    /// What the fetch standard lets a page send unasked: these, with a
    /// form's or plain text's Content-Type.
    private static let safelisted: Set<String> = ["accept", "accept-language", "content-language", "content-type"]
    private static let simpleTypes: Set<String> = ["application/x-www-form-urlencoded", "multipart/form-data", "text/plain"]
    /// What WebKit puts on a request itself, which the page didn't set and
    /// a browser doesn't ask about: an EventSource's Cache-Control and
    /// Last-Event-ID among them. A page setting one of these itself is sent
    /// unasked: the answer's CORS still holds.
    private static let browsers: Set<String> = ["origin", "referer", "user-agent", "accept-encoding", "connection", "host",
                                                "content-length", "cookie", "cache-control", "pragma", "last-event-id"]

    /// Nil when the request goes without asking first. A preflight from
    /// WebKit itself (OPTIONS with Access-Control-Request-Method) is passed
    /// on as it is.
    static func preflight(method: String, headers: [String: String]) -> Preflight? {
        let method = method.uppercased()
        if method == "OPTIONS", headers.keys.contains(where: { $0.lowercased() == "access-control-request-method" }) { return nil }
        var asked: [String] = []
        for (name, value) in headers {
            let name = name.lowercased()
            if browsers.contains(name) || name.hasPrefix("sec-") { continue }
            if safelisted.contains(name) {
                guard name == "content-type" else { continue }
                let essence = value.split(separator: ";", maxSplits: 1).first.map { $0.trimmingCharacters(in: .whitespaces).lowercased() } ?? ""
                if simpleTypes.contains(essence) { continue }
            }
            asked.append(name)
        }
        guard !simpleMethods.contains(method) || !asked.isEmpty else { return nil }
        return Preflight(method: method, headers: Array(Set(asked)).sorted())
    }

    /// The preflight's request, as a browser sends it.
    static func request(for preflight: Preflight, to url: URL, origin: String) -> URLRequest {
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData)
        request.httpMethod = "OPTIONS"
        request.setValue(origin, forHTTPHeaderField: "Origin")
        request.setValue(preflight.method, forHTTPHeaderField: "Access-Control-Request-Method")
        if !preflight.headers.isEmpty {
            request.setValue(preflight.headers.joined(separator: ","), forHTTPHeaderField: "Access-Control-Request-Headers")
        }
        return request
    }

    /// Whether the server's answer to the preflight allows the request: an
    /// ok status, the site's origin (or any), the method and every header
    /// asked about. Authorization is never covered by a wildcard.
    static func allows(_ preflight: Preflight, origin: String, answer: HTTPURLResponse) -> Bool {
        guard (200...299).contains(answer.statusCode), allowsOrigin(origin, answer: answer) else { return false }
        let methods = list(answer.value(forHTTPHeaderField: "Access-Control-Allow-Methods"))
        if !simpleMethods.contains(preflight.method),
           !methods.contains("*"), !methods.contains(where: { $0.uppercased() == preflight.method }) {
            return false
        }
        let headers = Set(list(answer.value(forHTTPHeaderField: "Access-Control-Allow-Headers")).map { $0.lowercased() })
        return preflight.headers.allSatisfy { headers.contains($0) || (headers.contains("*") && $0 != "authorization") }
    }

    /// Whether an answer may be read by the site: its
    /// Access-Control-Allow-Origin names the site, or any. WebKit checks the
    /// same; checked here too, so nothing of a server that didn't allow the
    /// site reaches its page whatever WebKit does with an app's scheme.
    static func allowsOrigin(_ origin: String, answer: HTTPURLResponse) -> Bool {
        guard let allowed = answer.value(forHTTPHeaderField: "Access-Control-Allow-Origin")?
            .trimmingCharacters(in: .whitespaces) else { return false }
        return allowed == "*" || allowed.lowercased() == origin.lowercased()
    }

    private static func list(_ header: String?) -> [String] {
        (header ?? "").split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
    }

    /// The server's headers as the page gets them: no cookies, and nothing
    /// that describes the body as it came over the wire, since URLSession
    /// hands it on decoded.
    static func passed(_ answer: HTTPURLResponse) -> [String: String] {
        var out: [String: String] = [:]
        for (key, value) in answer.allHeaderFields {
            guard let key = key as? String, let value = value as? String,
                  !["set-cookie", "set-cookie2", "content-encoding", "content-length"].contains(key.lowercased()) else { continue }
            out[key] = value
        }
        return out
    }

    // MARK: - the handler

    /// Answers lun-local: for every web tab (see attach), each request
    /// checked as it comes.
    @MainActor
    final class Handler: NSObject, WKURLSchemeHandler, URLSessionDataDelegate {
        static let shared = Handler()

        /// One request on its way: the page's task, and what it stands for.
        private final class Asked {
            let task: any WKURLSchemeTask
            weak var web: WKWebView?
            let target: URL
            let origin: String
            var answered = false
            init(task: any WKURLSchemeTask, web: WKWebView, target: URL, origin: String) {
                self.task = task
                self.web = web
                self.target = target
                self.origin = origin
            }
        }

        /// By the URLSession task asking for it.
        private var asked: [Int: Asked] = [:]
        /// The URLSession task for each page task, to stop it with.
        private var going: [ObjectIdentifier: URLSessionTask] = [:]

        /// Nothing kept between requests: no cookies, no cache. Straight
        /// to the server, never through a proxy: it is on this Mac.
        private lazy var session: URLSession = {
            let configuration = URLSessionConfiguration.ephemeral
            configuration.httpShouldSetCookies = false
            configuration.httpCookieAcceptPolicy = .never
            configuration.httpCookieStorage = nil
            configuration.urlCache = nil
            configuration.urlCredentialStorage = nil
            configuration.connectionProxyDictionary = [:]
            // A stream of server-sent events can be quiet for long; the page
            // ends it when it wants.
            configuration.timeoutIntervalForRequest = 24 * 3600
            return URLSession(configuration: configuration, delegate: self, delegateQueue: .main)
        }()

        func webView(_ webView: WKWebView, start task: any WKURLSchemeTask) {
            let request = task.request
            guard let url = request.url, let target = LocalServers.target(of: url) else {
                return refuse(task, in: webView, "it isn't a server on this Mac")
            }
            let shy = !webView.configuration.websiteDataStore.isPersistent
            guard let page = request.mainDocumentURL ?? webView.url, page.host() == webView.url?.host(),
                  LocalServers.applies(page, shy: shy), let origin = LocalServers.origin(of: page) else {
                return refuse(task, in: webView, "Reach Servers on This Mac is off for this site")
            }
            let headers = request.allHTTPHeaderFields ?? [:]
            let originHeader = headers.first { $0.key.lowercased() == "origin" }?.value
            guard LocalServers.fromPage(page, frame: frame(of: task), originHeader: originHeader) else {
                return refuse(task, in: webView, "only the site's own page may reach servers on this Mac, not a frame in it")
            }
            var forward = URLRequest(url: target, cachePolicy: .reloadIgnoringLocalCacheData)
            forward.httpMethod = request.httpMethod ?? "GET"
            for (name, value) in headers where !["cookie", "host", "content-length"].contains(name.lowercased()) {
                forward.setValue(value, forHTTPHeaderField: name)
            }
            forward.setValue(origin, forHTTPHeaderField: "Origin")
            if let body = request.httpBody {
                forward.httpBody = body
            } else if let stream = request.httpBodyStream {
                forward.httpBodyStream = stream
            }
            let me = Asked(task: task, web: webView, target: target, origin: origin)
            guard let preflight = LocalServers.preflight(method: forward.httpMethod ?? "GET", headers: headers) else {
                return send(forward, for: me)
            }
            // Asked first, as a browser asks: nothing of the request itself
            // reaches the server unless the answer allows it. The answer
            // comes on the main queue, the session's.
            let ask = session.dataTask(with: LocalServers.request(for: preflight, to: target, origin: origin)) { [weak self] _, response, error in
                MainActor.assumeIsolated {
                    // Stopped by WebKit meanwhile: nothing more to its task.
                    guard let self, self.going.removeValue(forKey: ObjectIdentifier(task)) != nil else { return }
                    guard error == nil, let answer = response as? HTTPURLResponse,
                          LocalServers.allows(preflight, origin: origin, answer: answer) else {
                        return self.refuse(task, in: webView,
                                           "the server's CORS preflight doesn't allow \(preflight.method)"
                                               + (preflight.headers.isEmpty ? "" : " with \(preflight.headers.joined(separator: ", "))")
                                               + " from \(origin)", target: target)
                    }
                    self.send(forward, for: me)
                }
            }
            going[ObjectIdentifier(task)] = ask
            ask.resume()
        }

        func webView(_ webView: WKWebView, stop task: any WKURLSchemeTask) {
            guard let request = going.removeValue(forKey: ObjectIdentifier(task)) else { return }
            asked[request.taskIdentifier] = nil
            request.cancel()
        }

        private func send(_ request: URLRequest, for me: Asked) {
            let request = session.dataTask(with: request)
            asked[request.taskIdentifier] = me
            going[ObjectIdentifier(me.task)] = request
            request.resume()
        }

        /// The frame WebKit says the request came from. The name is outside
        /// the public framework, so it is asked first; without it the
        /// Origin header decides.
        private func frame(of task: any WKURLSchemeTask) -> Frame? {
            let get = NSSelectorFromString("_frame")
            guard let object = task as? NSObject, object.responds(to: get),
                  let info = object.perform(get)?.takeUnretainedValue() as? WKFrameInfo else { return nil }
            let origin = info.securityOrigin
            let host = origin.host.contains(":") ? "[\(origin.host)]" : origin.host
            return Frame(main: info.isMainFrame, origin: Browser.origin(origin.protocol, host, origin.port))
        }

        /// Failed, and why said in the page's console, for the developer
        /// wondering why their server never heard.
        private func refuse(_ task: any WKURLSchemeTask, in web: WKWebView?, _ why: String, target: URL? = nil) {
            task.didFailWithError(URLError(.resourceUnavailable))
            let address = target?.absoluteString ?? task.request.url?.absoluteString ?? ""
            web?.callAsyncJavaScript("console.warn(message)", arguments: ["message": "Lun didn't reach \(address): \(why)."],
                                     in: nil, in: .page, completionHandler: nil)
        }

        /// The request is over, from either end: nothing more goes to its
        /// page task.
        private func end(_ request: URLSessionTask) -> Asked? {
            guard let me = asked.removeValue(forKey: request.taskIdentifier) else { return nil }
            going[ObjectIdentifier(me.task)] = nil
            return me
        }

        nonisolated func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                                    newRequest request: URLRequest, completionHandler: @escaping @Sendable (URLRequest?) -> Void) {
            MainActor.assumeIsolated {
                guard let me = asked[task.taskIdentifier] else { return completionHandler(nil) }
                guard LocalServers.follows(from: me.target, to: request.url) else {
                    _ = end(task)
                    task.cancel()
                    refuse(me.task, in: me.web, "it redirected to \(request.url?.absoluteString ?? "elsewhere"), another server", target: me.target)
                    return completionHandler(nil)
                }
                completionHandler(request)
            }
        }

        nonisolated func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive response: URLResponse,
                                    completionHandler: @escaping @Sendable (URLSession.ResponseDisposition) -> Void) {
            MainActor.assumeIsolated {
                guard let me = asked[dataTask.taskIdentifier] else { return completionHandler(.cancel) }
                guard let answer = response as? HTTPURLResponse, let url = me.task.request.url else {
                    _ = end(dataTask)
                    me.task.didFailWithError(URLError(.badServerResponse))
                    return completionHandler(.cancel)
                }
                guard LocalServers.allowsOrigin(me.origin, answer: answer) else {
                    _ = end(dataTask)
                    refuse(me.task, in: me.web, "its answer has no Access-Control-Allow-Origin for \(me.origin)", target: me.target)
                    return completionHandler(.cancel)
                }
                let passed = HTTPURLResponse(url: url, statusCode: answer.statusCode, httpVersion: "HTTP/1.1",
                                             headerFields: LocalServers.passed(answer))
                me.answered = true
                me.task.didReceive(passed ?? answer)
                completionHandler(.allow)
            }
        }

        nonisolated func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
            MainActor.assumeIsolated {
                guard let me = asked[dataTask.taskIdentifier], me.answered else { return }
                me.task.didReceive(data)
            }
        }

        nonisolated func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
            MainActor.assumeIsolated {
                guard let me = end(task) else { return }
                if let error {
                    me.task.didFailWithError(error)
                } else if me.answered {
                    me.task.didFinish()
                } else {
                    me.task.didFailWithError(URLError(.badServerResponse))
                }
            }
        }
    }
}
