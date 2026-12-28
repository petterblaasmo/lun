import Foundation

// Wi-Fi that wants a sign-in first: a café's, a hotel's, a campus's (#508).
// Until you sign in, its gateway answers for every site itself, so an https
// page meets the gateway's certificate instead of the site's. Lun asked
// whether to trust it, "can't prove who it is" on every site, and Continue
// Anyway showed the sign-in page under the site's name.
//
// So before that question is asked about a public name, and when a page times
// out or is refused, Lun looks once at the page macOS itself looks at,
// captive.apple.com's, over plain http. On an open network it says Success;
// behind a gateway it is sent to the sign-in page, or answered with it. Only
// then, never in the background, with no cookies, and the way the page went:
// through its space's proxy or the one in Settings, when one is set. The
// gateway's certificate is never trusted for it: the page fails as it would
// have, and says to sign in.

enum CaptivePortal {
    enum Verdict: Equatable, Sendable {
        case online
        /// Held for a sign-in: at the page the gateway named, if it did.
        case signIn(URL?)
        /// No answer, or one that says nothing either way.
        case unknown
    }

    /// The page macOS looks at for the same reason. A gateway that lets this
    /// one name through while holding the rest isn't caught by it, and gets
    /// the certificate question as before.
    static let check = URL(string: "http://captive.apple.com/hotspot-detect.html")!

    /// Where to send you to sign in: the gateway's page, or this check page,
    /// which a gateway that names no page answers with its own.
    static func signInPage(_ named: URL?) -> URL { named ?? check }

    /// What the check page's answer says.
    static func verdict(status: Int, location: String?, body: Data) -> Verdict {
        switch status {
        case 200..<300:
            let text = String(decoding: body.prefix(4096), as: UTF8.self).lowercased()
                .filter { !$0.isWhitespace }
            return text.contains("<title>success</title>") ? .online : .signIn(nil)
        case 300..<400:
            // Only a web page is somewhere to send you: a javascript: or
            // file: address from a gateway is not followed.
            let page = location.flatMap { URL(string: $0, relativeTo: check)?.absoluteURL }
            guard let page, let scheme = page.scheme?.lowercased(), scheme == "http" || scheme == "https",
                  page.host() != nil
            else { return .signIn(nil) }
            return .signIn(page)
        case 511:
            // Network Authentication Required: a gateway saying so outright.
            return .signIn(nil)
        default:
            // A firewall or a proxy refusing captive.apple.com is no sign-in.
            return .unknown
        }
    }

    /// Could a gateway be standing in for this name? Public names only: a
    /// router, a printer, a .local name or an address on this network really
    /// is what answers, and its own certificate is still asked about.
    static func mayBeHeld(_ host: String) -> Bool {
        let host = host.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "."))
        guard host.contains("."), !Hosts.isAddress(host) else { return false }
        return ![".local", ".localhost", ".lan", ".home", ".internal", ".localdomain", ".home.arpa"]
            .contains { host.hasSuffix($0) }
    }

    /// The certificate failures a gateway makes.
    static let certificateCodes: Set<Int> = [
        NSURLErrorSecureConnectionFailed, NSURLErrorServerCertificateHasBadDate,
        NSURLErrorServerCertificateUntrusted, NSURLErrorServerCertificateHasUnknownRoot,
        NSURLErrorServerCertificateNotYetValid,
    ]

    /// The other failures a gateway makes: a connection held until it times
    /// out, refused, or dropped. Not a site that isn't there.
    static let heldCodes: Set<Int> = certificateCodes.union([
        NSURLErrorTimedOut, NSURLErrorCannotConnectToHost, NSURLErrorNetworkConnectionLost,
    ])

    // MARK: Looking

    /// Several tabs failing at once share one look, and its answer for a
    /// moment after; nothing is kept longer, so signing in and trying again
    /// is looked at afresh. Kept by the route it went ("" for the browser's):
    /// what one way out says of the network isn't what another does.
    @MainActor private static var looking: [String: Task<Verdict, Never>] = [:]
    @MainActor private static var last: [String: (at: Date, verdict: Verdict)] = [:]

    /// `route`: the way out of the page it is asked about (SpaceProxy).
    @MainActor static func look(route: String? = nil) async -> Verdict {
        // A test world never reaches the real captive.apple.com: only its own
        // stand-in, a test's URLProtocol or the world's proxy.
        if Store.testing, ProxyNetwork.configuration(route: route) == nil, ProxyNetwork.testProtocols.isEmpty { return .unknown }
        let way = ProxyNetwork.own(route) ?? ""
        if let last = last[way], Date().timeIntervalSince(last.at) < 2 { return last.verdict }
        if let looking = looking[way] { return await looking.value }
        let task = Task.detached { await fetch(route: route) }
        looking[way] = task
        let verdict = await task.value
        looking[way] = nil
        last[way] = (Date(), verdict)
        return verdict
    }

    /// For a test: the next look asks again.
    @MainActor static func forget() { last.removeAll() }

    private static func fetch(route: String?) async -> Verdict {
        let configuration = URLSessionConfiguration.ephemeral
        // Long enough for a slow café, short enough that the question it
        // stands before isn't kept waiting long when nothing answers.
        configuration.timeoutIntervalForRequest = 4
        configuration.timeoutIntervalForResource = 5
        configuration.waitsForConnectivity = false
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        configuration.urlCache = nil
        configuration.httpCookieStorage = nil
        configuration.httpShouldSetCookies = false
        ProxyNetwork.stamp(configuration, route: route)
        let session = URLSession(configuration: configuration, delegate: Stay(), delegateQueue: nil)
        defer { session.finishTasksAndInvalidate() }
        do {
            let (data, response) = try await session.data(from: check)
            guard let http = response as? HTTPURLResponse else { return .unknown }
            return verdict(status: http.statusCode, location: http.value(forHTTPHeaderField: "Location"), body: data)
        } catch {
            return .unknown
        }
    }

    /// The gateway's redirect is the answer, not somewhere to go: where it
    /// points is read, and nothing is fetched from there.
    private final class Stay: NSObject, URLSessionTaskDelegate {
        func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                        newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
            completionHandler(nil)
        }
    }
}
