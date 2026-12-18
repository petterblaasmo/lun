import WebKit
import XCTest
@testable import Search

/// Reach Servers on This Mac (LocalServers.swift): which addresses the
/// page's script sends to lun-local: and which the handler serves, the
/// CORS preflight it sends and what answer allows the request, a redirect
/// to another server refused, and only the site's own top page served.
@MainActor
final class LocalServersTests: XCTestCase {
    override class func setUp() {
        TestWorld.enter()
        super.setUp()
    }

    /// The page's own function, run in a page at `base`.
    private func swapped(_ inputs: [String], base: String = "https://studio.example.com/app/") async throws -> [String?] {
        let view = WKWebView()
        let loaded = Loaded()
        view.navigationDelegate = loaded
        await withCheckedContinuation { (done: CheckedContinuation<Void, Never>) in
            loaded.done = done
            view.loadHTMLString("<!doctype html><title>t</title>", baseURL: URL(string: base))
        }
        view.navigationDelegate = nil
        let answer = try await view.callAsyncJavaScript("const swap = \(LocalServers.swap); return JSON.stringify(inputs.map(swap));",
                                                        arguments: ["inputs": inputs], contentWorld: .page)
        let json = try XCTUnwrap(answer as? String)
        return try XCTUnwrap(JSONSerialization.jsonObject(with: Data(json.utf8)) as? [Any]).map { $0 as? String }
    }

    private final class Loaded: NSObject, WKNavigationDelegate {
        var done: CheckedContinuation<Void, Never>?
        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            done?.resume()
            done = nil
        }
    }

    func testThePageSendsOnlyHttpOnThisMac() async throws {
        let got = try await swapped([
            "http://127.0.0.1:2024/info?x=1#top", "http://localhost:3000/", "http://LOCALHOST/a", "http://[::1]:8080/runs",
            "http://127.1/x", "http://127.255.0.9:1/", "//127.0.0.1:2024/x",
            "https://127.0.0.1:2024/", "http://example.com/", "http://127.0.0.1.example.com/", "http://10.0.0.1/",
            "http://app.localhost/", "http://user:pw@127.0.0.1/", "ws://127.0.0.1:2024/", "/relative", "not a url",
        ])
        XCTAssertEqual(got, [
            "lun-local://127.0.0.1:2024/info?x=1", "lun-local://localhost:3000/", "lun-local://localhost/a", "lun-local://[::1]:8080/runs",
            "lun-local://127.0.0.1/x", "lun-local://127.255.0.9:1/",
            // Relative to an https page: https, left alone.
            nil,
            nil, nil, nil, nil, nil, nil, nil, nil, nil,
        ])
        let fromHttp = try await swapped(["//127.0.0.1:2024/x", "/x"], base: "http://127.0.0.1:2024/")
        XCTAssertEqual(fromHttp, ["lun-local://127.0.0.1:2024/x", "lun-local://127.0.0.1:2024/x"])
    }

    func testTheHandlerServesOnlyServersOnThisMac() {
        let target = { LocalServers.target(of: URL(string: $0)!)?.absoluteString }
        XCTAssertEqual(target("lun-local://127.0.0.1:2024/info?x=1"), "http://127.0.0.1:2024/info?x=1")
        XCTAssertEqual(target("lun-local://localhost/a"), "http://localhost/a")
        XCTAssertEqual(target("lun-local://[::1]:8080/runs"), "http://[::1]:8080/runs")
        XCTAssertEqual(target("lun-local://127.9.8.7:1/"), "http://127.9.8.7:1/")
        for refused in ["lun-local://example.com/", "lun-local://10.0.0.1:2024/", "lun-local://127.0.0.1.example.com/",
                        "lun-local://user@127.0.0.1/", "http://127.0.0.1:2024/", "lun-local://app.localhost/"] {
            XCTAssertNil(target(refused), refused)
        }
    }

    func testOnlyTheSitesOwnTopPage() {
        let page = URL(string: "https://smith.langchain.com/studio/?baseUrl=x")!
        let mine = "https://smith.langchain.com"
        XCTAssertEqual(LocalServers.origin(of: page), mine)
        XCTAssertEqual(LocalServers.origin(of: URL(string: "https://localhost:8443/x")!), "https://localhost:8443")
        XCTAssertTrue(LocalServers.fromPage(page, frame: .init(main: true, origin: mine), originHeader: mine))
        XCTAssertTrue(LocalServers.fromPage(page, frame: .init(main: true, origin: mine), originHeader: nil))
        XCTAssertTrue(LocalServers.fromPage(page, frame: nil, originHeader: mine))
        // A frame of another site, or a frame at all.
        XCTAssertFalse(LocalServers.fromPage(page, frame: .init(main: false, origin: "https://ads.example"), originHeader: "https://ads.example"))
        XCTAssertFalse(LocalServers.fromPage(page, frame: .init(main: false, origin: mine), originHeader: mine))
        XCTAssertFalse(LocalServers.fromPage(page, frame: nil, originHeader: "https://ads.example"))
        XCTAssertFalse(LocalServers.fromPage(page, frame: .init(main: true, origin: mine), originHeader: "https://ads.example"))
        // Nothing to tell by: refused.
        XCTAssertFalse(LocalServers.fromPage(page, frame: nil, originHeader: nil))
    }

    func testWhatIsAskedFirst() {
        XCTAssertNil(LocalServers.preflight(method: "GET", headers: [:]))
        XCTAssertNil(LocalServers.preflight(method: "post", headers: ["Content-Type": "text/plain;charset=UTF-8", "Accept": "*/*"]))
        // What WebKit puts on an EventSource's request itself.
        XCTAssertNil(LocalServers.preflight(method: "GET", headers: ["Accept": "text/event-stream", "Cache-Control": "no-cache",
                                                                     "Last-Event-ID": "4", "Origin": "https://a.example",
                                                                     "User-Agent": "x", "Referer": "https://a.example/"]))
        XCTAssertEqual(LocalServers.preflight(method: "POST", headers: ["Content-Type": "application/json"]),
                       .init(method: "POST", headers: ["content-type"]))
        XCTAssertEqual(LocalServers.preflight(method: "put", headers: [:]), .init(method: "PUT", headers: []))
        XCTAssertEqual(LocalServers.preflight(method: "GET", headers: ["X-Api-Key": "k", "Authorization": "Bearer t", "Accept": "*/*"]),
                       .init(method: "GET", headers: ["authorization", "x-api-key"]))
        // WebKit's own preflight goes on as it is.
        XCTAssertNil(LocalServers.preflight(method: "OPTIONS", headers: ["Access-Control-Request-Method": "PUT"]))

        let asked = LocalServers.request(for: .init(method: "PUT", headers: ["content-type", "x-api-key"]),
                                         to: URL(string: "http://127.0.0.1:2024/runs")!, origin: "https://a.example")
        XCTAssertEqual(asked.httpMethod, "OPTIONS")
        XCTAssertEqual(asked.value(forHTTPHeaderField: "Origin"), "https://a.example")
        XCTAssertEqual(asked.value(forHTTPHeaderField: "Access-Control-Request-Method"), "PUT")
        XCTAssertEqual(asked.value(forHTTPHeaderField: "Access-Control-Request-Headers"), "content-type,x-api-key")
    }

    private func answer(_ headers: [String: String], status: Int = 204) -> HTTPURLResponse {
        HTTPURLResponse(url: URL(string: "http://127.0.0.1:2024/")!, statusCode: status, httpVersion: "HTTP/1.1", headerFields: headers)!
    }

    func testWhatTheServerHasToAllow() {
        let origin = "https://smith.langchain.com"
        let put = LocalServers.Preflight(method: "PUT", headers: ["content-type", "x-api-key"])
        XCTAssertTrue(LocalServers.allows(put, origin: origin, answer: answer([
            "Access-Control-Allow-Origin": origin, "Access-Control-Allow-Methods": "GET, PUT",
            "Access-Control-Allow-Headers": "Content-Type, X-API-Key",
        ])))
        XCTAssertTrue(LocalServers.allows(put, origin: origin, answer: answer([
            "Access-Control-Allow-Origin": "*", "Access-Control-Allow-Methods": "*", "Access-Control-Allow-Headers": "*",
        ], status: 200)))
        // Another origin, none, the method or a header left out, a failing status.
        XCTAssertFalse(LocalServers.allows(put, origin: origin, answer: answer([
            "Access-Control-Allow-Origin": "https://other.example", "Access-Control-Allow-Methods": "PUT", "Access-Control-Allow-Headers": "*",
        ])))
        XCTAssertFalse(LocalServers.allows(put, origin: origin, answer: answer(["Access-Control-Allow-Methods": "PUT"])))
        XCTAssertFalse(LocalServers.allows(put, origin: origin, answer: answer([
            "Access-Control-Allow-Origin": origin, "Access-Control-Allow-Methods": "GET, POST", "Access-Control-Allow-Headers": "*",
        ])))
        XCTAssertFalse(LocalServers.allows(put, origin: origin, answer: answer([
            "Access-Control-Allow-Origin": origin, "Access-Control-Allow-Methods": "PUT", "Access-Control-Allow-Headers": "content-type",
        ])))
        XCTAssertFalse(LocalServers.allows(put, origin: origin, answer: answer([
            "Access-Control-Allow-Origin": origin, "Access-Control-Allow-Methods": "PUT", "Access-Control-Allow-Headers": "*",
        ], status: 404)))
        // A simple method needs no Allow-Methods; Authorization is never a wildcard's.
        XCTAssertTrue(LocalServers.allows(.init(method: "POST", headers: ["content-type"]), origin: origin, answer: answer([
            "Access-Control-Allow-Origin": origin, "Access-Control-Allow-Headers": "content-type",
        ])))
        XCTAssertFalse(LocalServers.allows(.init(method: "GET", headers: ["authorization"]), origin: origin, answer: answer([
            "Access-Control-Allow-Origin": origin, "Access-Control-Allow-Headers": "*",
        ])))

        XCTAssertTrue(LocalServers.allowsOrigin(origin, answer: answer(["Access-Control-Allow-Origin": origin], status: 200)))
        XCTAssertTrue(LocalServers.allowsOrigin(origin, answer: answer(["Access-Control-Allow-Origin": "*"], status: 200)))
        XCTAssertFalse(LocalServers.allowsOrigin(origin, answer: answer([:], status: 200)))
        XCTAssertFalse(LocalServers.allowsOrigin(origin, answer: answer(["Access-Control-Allow-Origin": "null"], status: 200)))
    }

    func testCookiesAndTheWireEncodingStayBehind() {
        let passed = LocalServers.passed(answer(["Set-Cookie": "a=b", "Content-Encoding": "gzip", "Content-Length": "9",
                                                 "Content-Type": "text/event-stream", "Access-Control-Allow-Origin": "*"], status: 200))
        XCTAssertEqual(Set(passed.keys.map { $0.lowercased() }), ["content-type", "access-control-allow-origin"])
    }

    func testARedirectStaysOnTheSameServer() {
        let from = URL(string: "http://127.0.0.1:2024/a")!
        XCTAssertTrue(LocalServers.follows(from: from, to: URL(string: "http://127.0.0.1:2024/b?c")))
        XCTAssertFalse(LocalServers.follows(from: from, to: URL(string: "http://127.0.0.1:2025/a")))
        XCTAssertFalse(LocalServers.follows(from: from, to: URL(string: "http://localhost:2024/a")))
        XCTAssertFalse(LocalServers.follows(from: from, to: URL(string: "http://example.com/a")))
        XCTAssertFalse(LocalServers.follows(from: from, to: URL(string: "https://127.0.0.1:2024/a")))
        XCTAssertFalse(LocalServers.follows(from: from, to: nil))
        XCTAssertTrue(LocalServers.follows(from: URL(string: "http://localhost/a")!, to: URL(string: "http://localhost:80/b")))
    }

    func testTheSwitchKeepsNothingOff() {
        let host = "studio-\(UUID().uuidString).example"
        XCTAssertFalse(LocalServers.chosen(host))
        LocalServers.set(true, for: host)
        XCTAssertTrue(LocalServers.chosen(host))
        LocalServers.set(false, for: host)
        XCTAssertNil(Store.settings.object(forKey: LocalServers.prefix + host))
    }
}
