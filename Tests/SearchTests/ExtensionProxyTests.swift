import Foundation
import Network
import WebKit
import XCTest
@testable import Search

/// chrome.proxy.settings as Lun follows it (ExtensionProxy.swift): the
/// rules read from what an extension set, its PAC script run, and the relay
/// that every store is pointed at while an extension holds the proxy.
final class ExtensionProxyTests: XCTestCase {

    // MARK: - rules

    func testPACAnswersAreReadInOrderAndWhatCantBeFollowedIsSkipped() {
        XCTAssertEqual(ProxyRoute.parse(pac: "PROXY 127.0.0.1:8080; SOCKS5 proxy.example:1080; DIRECT"),
                       [.http("127.0.0.1", 8080), .socks5("proxy.example", 1080), .direct])
        XCTAssertEqual(ProxyRoute.parse(pac: "HTTPS secure.example:443; PROXY [::1]:3128"), [.http("::1", 3128)])
        XCTAssertEqual(ProxyRoute.parse(pac: "SOCKS socks.example"), [.socks5("socks.example", 1080)])
        XCTAssertEqual(ProxyRoute.parse(pac: "QUIC q.example:443"), [], "nothing usable is no way out, not direct")
        XCTAssertEqual(ProxyRoute.parse(pac: "PROXY bad:port"), [])
        XCTAssertEqual(ProxyRoute.parse(pac: "HTTPS secure.example:443; SOCKS4 old.example:1080"), [])
        XCTAssertEqual(ProxyRoute.parse(pac: "HTTPS secure.example:443; PROXY p.example:3128; DIRECT"),
                       [.http("p.example", 3128), .direct], "the next one it can use, in the script's order")
    }

    /// A script that names only servers Lun can't use stops the page, even
    /// one that isn't mandatory: it answered, and direct wasn't the answer.
    func testAPACAnswerWithNothingUsableNeverGoesDirect() async throws {
        let rules = try XCTUnwrap(try ExtensionProxyRules.read(["mode": "pac_script", "pacScript": [
            "data": "function FindProxyForURL(url, host) { return \"HTTPS secure.example:443; QUIC secure.example:443\"; }",
        ]]))
        let routes = await rules.routes(url: "https://news.example/", host: "news.example")
        XCTAssertEqual(routes, [])
    }

    func testSystemAndAutoDetectLeaveTheProxyToLun() throws {
        XCTAssertNil(try ExtensionProxyRules.read(["mode": "system"]))
        XCTAssertNil(try ExtensionProxyRules.read(["mode": "auto_detect"]))
        XCTAssertNil(try ExtensionProxyRules.read(nil))
    }

    func testWhatCantBeFollowedIsRefusedWhenSet() {
        XCTAssertThrowsError(try ExtensionProxyRules.read(["mode": "pac_script", "pacScript": ["url": "https://example.com/proxy.pac"]]))
        XCTAssertThrowsError(try ExtensionProxyRules.read(["mode": "fixed_servers", "rules": ["singleProxy": ["scheme": "quic", "host": "q"]]]))
        XCTAssertThrowsError(try ExtensionProxyRules.read(["mode": "fixed_servers", "rules": [:]]))
        XCTAssertThrowsError(try ExtensionProxyRules.read(["mode": "nonsense"]))
    }

    /// One server of a kind Lun can't use refuses the whole setting: left
    /// out, every page it was for went straight out, with the extension told
    /// it was in control.
    func testAnyServerLunCantUseRefusesTheWholeSetting() throws {
        let good: [String: Any] = ["scheme": "socks5", "host": "s.example", "port": 1080]
        func read(_ rules: [String: Any]) throws -> ExtensionProxyRules? {
            try ExtensionProxyRules.read(["mode": "fixed_servers", "rules": rules])
        }
        for scheme in ["https", "socks4", "quic"] {
            let bad: [String: Any] = ["scheme": scheme, "host": "x.example", "port": 443]
            for (key, other) in [("proxyForHttps", "proxyForHttp"), ("proxyForHttp", "proxyForHttps"), ("fallbackProxy", "proxyForHttp")] {
                XCTAssertThrowsError(try read([key: bad, other: good]), "\(scheme) as \(key)") {
                    XCTAssertTrue($0.localizedDescription.contains(key), "says which: \($0.localizedDescription)")
                }
            }
            XCTAssertThrowsError(try read(["singleProxy": bad]))
        }
        for port in [0, -1, 70_000] {
            XCTAssertThrowsError(try read(["singleProxy": ["host": "p.example", "port": port]]), "\(port)")
        }
        XCTAssertThrowsError(try read(["proxyForHttp": good, "proxyForHttps": ["scheme": "http", "host": ""]]))
        // null is a field left out.
        XCTAssertNotNil(try read(["proxyForHttp": good, "proxyForHttps": NSNull(), "singleProxy": NSNull()]))
        XCTAssertNotNil(try read(["singleProxy": ["host": "p.example", "port": NSNull()]]))
        XCTAssertThrowsError(try read(["singleProxy": NSNull()]))
    }

    /// A tunnel to a port of its own may carry an http page: with a server
    /// for http alone, it goes to that one. Plain https still goes as the
    /// extension left it, direct.
    func testAnHTTPPageOnAnotherPortIsntSentDirect() async throws {
        let rules = try XCTUnwrap(try ExtensionProxyRules.read([
            "mode": "fixed_servers", "rules": ["proxyForHttp": ["host": "h.example", "port": 3128]],
        ]))
        let tunnel = try XCTUnwrap(ExtensionProxyRelay.Head.read(Data("CONNECT news.example:8080 HTTP/1.1\r\n\r\n".utf8)))
        var routes = await rules.routes(url: tunnel.url, host: tunnel.host)
        XCTAssertEqual(routes, [.http("h.example", 3128)])
        let secure = try XCTUnwrap(ExtensionProxyRelay.Head.read(Data("CONNECT news.example:443 HTTP/1.1\r\n\r\n".utf8)))
        routes = await rules.routes(url: secure.url, host: secure.host)
        XCTAssertEqual(routes, [.direct])
    }

    func testFixedServersWithBypassList() async throws {
        let rules = try XCTUnwrap(try ExtensionProxyRules.read([
            "mode": "fixed_servers",
            "rules": [
                "proxyForHttps": ["scheme": "socks5", "host": "s.example", "port": 1081],
                "proxyForHttp": ["host": "h.example", "port": 3128],
                "bypassList": ["<local>", "*.corp.example", "10.0.0.0/8", "intranet.example:8080"],
            ],
        ]))
        var routes = await rules.routes(url: "https://news.example/", host: "news.example")
        XCTAssertEqual(routes, [.socks5("s.example", 1081)])
        routes = await rules.routes(url: "http://news.example/", host: "news.example")
        XCTAssertEqual(routes, [.http("h.example", 3128)])
        for host in ["printer", "a.corp.example", "corp.example", "10.1.2.3", "intranet.example"] {
            routes = await rules.routes(url: "https://\(host)/", host: host)
            XCTAssertEqual(routes, [.direct], host)
        }
        routes = await rules.routes(url: "https://11.1.2.3/", host: "11.1.2.3")
        XCTAssertEqual(routes, [.socks5("s.example", 1081)])
    }

    /// What Tailchrome sets while its helper's sign-in is still to come:
    /// everything to a port nothing listens on, but its probe to the helper.
    static let tailchrome = #"""
    function FindProxyForURL(url, host) {
      if (host === "tailchrome-proxy-auth.invalid") return "PROXY 127.0.0.1:62351";
      host = host.toLowerCase().replace(/\.$/, "");
      if (host.charAt(0) === "[" && host.charAt(host.length - 1) === "]") host = host.slice(1, -1);
      var proxy = "PROXY 127.0.0.1:1";
      var isIPv4 = /^\d{1,3}(?:\.\d{1,3}){3}$/.test(host);
      if (dnsDomainIs(host, ".tail0000.ts.net") || host === "tail0000.ts.net") return proxy;
      if (isIPv4 && isInNet(host, "100.64.0.0", "255.192.0.0")) return proxy;
      return "DIRECT";
    }
    """#

    func testTailchromesPACScript() async throws {
        let rules = try XCTUnwrap(try ExtensionProxyRules.read(["mode": "pac_script", "pacScript": ["data": Self.tailchrome, "mandatory": true]]))
        XCTAssertTrue(rules.mandatory)
        var routes = await rules.routes(url: "http://tailchrome-proxy-auth.invalid/", host: "tailchrome-proxy-auth.invalid")
        XCTAssertEqual(routes, [.http("127.0.0.1", 62351)])
        routes = await rules.routes(url: "https://nas.tail0000.ts.net/", host: "nas.tail0000.ts.net")
        XCTAssertEqual(routes, [.http("127.0.0.1", 1)])
        routes = await rules.routes(url: "https://100.80.1.2/", host: "100.80.1.2")
        XCTAssertEqual(routes, [.http("127.0.0.1", 1)])
        routes = await rules.routes(url: "https://example.com/", host: "example.com")
        XCTAssertEqual(routes, [.direct])
    }

    func testABrokenMandatoryScriptStopsEverythingAndAnOptionalOneGoesDirect() async throws {
        let broken = "function FindProxyForURL(url, host) { throw new Error('no'); }"
        let mandatory = try XCTUnwrap(try ExtensionProxyRules.read(["mode": "pac_script", "pacScript": ["data": broken, "mandatory": true]]))
        let optional = try XCTUnwrap(try ExtensionProxyRules.read(["mode": "pac_script", "pacScript": ["data": broken]]))
        let none = await mandatory.routes(url: "https://example.com/", host: "example.com")
        let direct = await optional.routes(url: "https://example.com/", host: "example.com")
        XCTAssertEqual(none, [])
        XCTAssertEqual(direct, [.direct])
    }

    func testPACHelpers() async {
        let script = PACScript("""
        function FindProxyForURL(url, host) {
          return [isPlainHostName(host), dnsDomainIs(host, ".example.com"), shExpMatch(url, "*://*.example.com/*"),
                  localHostOrDomainIs(host, "www.example.com"), dnsDomainLevels(host),
                  isInNet("192.168.1.20", "192.168.0.0", "255.255.0.0"), isInNet("10.0.0.1", "192.168.0.0", "255.255.0.0"),
                  typeof myIpAddress(), weekdayRange("SUN", "SAT"), timeRange(0, 23)].join(",");
        }
        """)
        let answer = await script.find(url: "https://a.example.com/x", host: "a.example.com")
        XCTAssertEqual(answer,
                       "false,true,true,false,2,true,false,string,true,true")
        let plain = await script.find(url: "http://www/", host: "www")
        XCTAssertEqual(plain?.prefix(5), "true,")
        let broken = await PACScript("not javascript (").find(url: "https://a/", host: "a")
        XCTAssertNil(broken)
        let number = await PACScript("function FindProxyForURL() { return 1; }").find(url: "https://a/", host: "a")
        XCTAssertNil(number)
    }

    func testRequestHeads() throws {
        let connect = try XCTUnwrap(ExtensionProxyRelay.Head.read(Data("CONNECT example.com:443 HTTP/1.1\r\nHost: example.com:443\r\n\r\n".utf8)))
        XCTAssertEqual(connect.host, "example.com")
        XCTAssertEqual(connect.port, 443)
        XCTAssertEqual(connect.url, "https://example.com/")
        XCTAssertNil(connect.forward)
        let v6 = try XCTUnwrap(ExtensionProxyRelay.Head.read(Data("CONNECT [fd7a:115c:a1e0::1]:8443 HTTP/1.1\r\n\r\n".utf8)))
        XCTAssertEqual(v6.host, "fd7a:115c:a1e0::1")
        XCTAssertEqual(v6.url, "https://[fd7a:115c:a1e0::1]:8443/")
        let plain = try XCTUnwrap(ExtensionProxyRelay.Head.read(Data(
            "GET http://nas.local:8080/a?b=1 HTTP/1.1\r\nHost: nas.local:8080\r\nProxy-Connection: keep-alive\r\n\r\n".utf8)))
        XCTAssertEqual(plain.url, "http://nas.local:8080/a?b=1")
        XCTAssertEqual(String(decoding: try XCTUnwrap(plain.forward), as: UTF8.self),
                       "GET /a?b=1 HTTP/1.1\r\nHost: nas.local:8080\r\n\r\n", "origin form, the Proxy- headers left behind")
        XCTAssertNil(ExtensionProxyRelay.Head.read(Data("GET / HTTP/1.1\r\n\r\n".utf8)))
    }

    func testChallengeRealm() {
        let head = Data("HTTP/1.1 407 Proxy Authentication Required\r\nProxy-Authenticate: Basic realm=\"tailchrome\"\r\n\r\n".utf8)
        XCTAssertEqual(ExtensionProxyRelay.status(head), 407)
        let (scheme, realm) = ExtensionProxyRelay.challenge(head)
        XCTAssertEqual(scheme, "basic")
        XCTAssertEqual(realm, "tailchrome")
    }

    // MARK: - the relay, end to end

    /// A TCP server on 127.0.0.1 that runs `handle` for each connection.
    final class Server: @unchecked Sendable {
        let listener: NWListener
        let queue = DispatchQueue(label: "test-server")
        var port: UInt16 = 0
        var connections: [NWConnection] = []

        init(_ handle: @escaping @Sendable (NWConnection) async -> Void) throws {
            let parameters = NWParameters.tcp
            parameters.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: .any)
            listener = try NWListener(using: parameters)
            listener.newConnectionHandler = { [weak self] connection in
                self?.connections.append(connection)
                connection.start(queue: self?.queue ?? .main)
                Task { await handle(connection) }
            }
        }

        func start() async throws {
            let ready = Once()
            try await withCheckedThrowingContinuation { (done: CheckedContinuation<Void, Error>) in
                listener.stateUpdateHandler = { state in
                    switch state {
                    case .ready: ready.run { done.resume() }
                    case .failed(let error): ready.run { done.resume(throwing: error) }
                    default: break
                    }
                }
                listener.start(queue: queue)
            }
            port = listener.port?.rawValue ?? 0
        }

        deinit { listener.cancel(); connections.forEach { $0.cancel() } }
    }

    /// Answers whatever it is sent with the same bytes.
    private func echo() async throws -> Server {
        let server = try Server { connection in
            while let data = try? await connection.receiveSome(), !data.isEmpty {
                try? await connection.sendAll(data)
            }
        }
        try await server.start()
        return server
    }

    /// An HTTP CONNECT proxy that wants Basic user:secret, and tunnels to
    /// the echo server whatever is asked for.
    private func signedProxy(to echo: UInt16, seen: Counter) async throws -> Server {
        let server = try Server { connection in
            guard let (head, _) = try? await connection.readHead() else { return }
            let text = String(decoding: head, as: UTF8.self)
            seen.add(text)
            let expected = "Proxy-Authorization: Basic " + Data("user:secret".utf8).base64EncodedString()
            guard text.hasPrefix("CONNECT "), text.contains(expected) else {
                try? await connection.sendAll(Data("HTTP/1.1 407 Proxy Authentication Required\r\nProxy-Authenticate: Basic realm=\"helper\"\r\nContent-Length: 0\r\n\r\n".utf8))
                connection.cancel()
                return
            }
            let onward = NWConnection(to: .hostPort(host: "127.0.0.1", port: .init(rawValue: echo)!), using: .tcp)
            guard (try? await onward.ready(on: .global())) != nil else { return }
            try? await connection.sendAll(Data("HTTP/1.1 200 Connection Established\r\n\r\n".utf8))
            Task { while let d = try? await connection.receiveSome(), !d.isEmpty { try? await onward.sendAll(d) } }
            while let d = try? await onward.receiveSome(), !d.isEmpty { try? await connection.sendAll(d) }
        }
        try await server.start()
        return server
    }

    final class Counter: @unchecked Sendable {
        private let lock = NSLock()
        private var heads: [String] = []
        func add(_ head: String) { lock.withLock { heads.append(head) } }
        var all: [String] { lock.withLock { heads } }
    }

    private func start(_ relay: ExtensionProxyRelay) async throws -> UInt16 {
        let port: UInt16? = await withCheckedContinuation { done in relay.start { done.resume(returning: $0) } }
        return try XCTUnwrap(port)
    }

    /// What WebKit signs in to a relay with.
    private func signIn(_ relay: ExtensionProxyRelay, private inPrivate: Bool = false) -> String {
        ProxyCredentials(username: ExtensionProxyRelay.username, password: inPrivate ? relay.privateSecret : relay.secret).header + "\r\n"
    }

    /// Opens a tunnel through the relay and says "ping" down it.
    private func ping(through relay: UInt16, to target: String, signIn: String) async throws -> (String, String) {
        let client = NWConnection(to: .hostPort(host: "127.0.0.1", port: .init(rawValue: relay)!), using: .tcp)
        defer { client.cancel() }
        try await client.ready(on: .global())
        try await client.sendAll(Data("CONNECT \(target) HTTP/1.1\r\nHost: \(target)\r\n\(signIn)\r\n".utf8))
        let (head, _) = try await client.readHead()
        let status = String(decoding: head, as: UTF8.self).components(separatedBy: "\r\n").first ?? ""
        guard status.contains(" 200 ") else { return (status, "") }
        try await client.sendAll(Data("ping".utf8))
        let back = try await client.readExactly(4)
        return (status, String(decoding: back, as: UTF8.self))
    }

    func testRelayAsksTheExtensionWhenItsProxyWantsASignIn() async throws {
        let echo = try await echo()
        let seen = Counter()
        let proxy = try await signedProxy(to: echo.port, seen: seen)
        let asked = Counter()
        let relay = ExtensionProxyRelay { challenge in
            asked.add("\(challenge.proxyHost):\(challenge.proxyPort) \(challenge.realm) \(challenge.url)")
            return ProxyCredentials(username: "user", password: "secret")
        }
        relay.rules = try ExtensionProxyRules.read(["mode": "pac_script", "pacScript": [
            "data": "function FindProxyForURL(url, host) { return 'PROXY 127.0.0.1:\(proxy.port)'; }", "mandatory": true]])
        let port = try await start(relay)
        defer { relay.stop() }

        var (status, back) = try await ping(through: port, to: "tailchrome-proxy-auth.invalid:443", signIn: signIn(relay))
        XCTAssertTrue(status.contains("200"), status)
        XCTAssertEqual(back, "ping")
        XCTAssertEqual(asked.all, ["127.0.0.1:\(proxy.port) helper https://tailchrome-proxy-auth.invalid/"])
        XCTAssertEqual(seen.all.count, 2, "once without a sign-in, once with")

        // The sign-in is kept for that proxy: the next tunnel isn't asked about.
        (status, back) = try await ping(through: port, to: "nas.tail0000.ts.net:443", signIn: signIn(relay))
        XCTAssertEqual(back, "ping")
        XCTAssertEqual(asked.all.count, 1)
        XCTAssertTrue(seen.all.last?.hasPrefix("CONNECT nas.tail0000.ts.net:443 ") == true)
    }

    /// macOS may pick a port for a connection's own end that was taken a
    /// moment before. It is asked again until it has one.
    func testAConnectionWhosePortIsTakenIsTriedAgain() async throws {
        let echo = try await echo()
        let taken = socket(AF_INET, SOCK_STREAM, 0)
        var address = sockaddr_in()
        address.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        address.sin_family = sa_family_t(AF_INET)
        address.sin_addr.s_addr = inet_addr("127.0.0.1")
        var size = socklen_t(MemoryLayout<sockaddr_in>.size)
        let held = withUnsafeMutablePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                Darwin.bind(taken, $0, size) == 0 && listen(taken, 1) == 0 && getsockname(taken, $0, &size) == 0
            }
        }
        XCTAssertTrue(held)
        let parameters = NWParameters.tcp
        parameters.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: try XCTUnwrap(.init(rawValue: UInt16(bigEndian: address.sin_port))))
        let connection = NWConnection(to: .hostPort(host: "127.0.0.1", port: try XCTUnwrap(.init(rawValue: echo.port))), using: parameters)
        defer { connection.cancel() }
        DispatchQueue.global().asyncAfter(deadline: .now() + 0.2) { close(taken) }
        try await connection.ready(on: .global())
        try await connection.sendAll(Data("ping".utf8))
        let back = try await connection.readExactly(4)
        XCTAssertEqual(back, Data("ping".utf8))
    }

    func testNoSignInIsA407AndABlockedRouteIsA502() async throws {
        let echo = try await echo()
        let proxy = try await signedProxy(to: echo.port, seen: Counter())
        let relay = ExtensionProxyRelay { _ in nil }
        relay.rules = try ExtensionProxyRules.read(["mode": "pac_script", "pacScript": ["data": """
            function FindProxyForURL(url, host) {
              return host === "blocked.example" ? "PROXY 127.0.0.1:1" : "PROXY 127.0.0.1:\(proxy.port)";
            }
            """, "mandatory": true]])
        let port = try await start(relay)
        defer { relay.stop() }
        var (status, _) = try await ping(through: port, to: "example.com:443", signIn: signIn(relay))
        XCTAssertTrue(status.contains("407"), status)
        (status, _) = try await ping(through: port, to: "blocked.example:443", signIn: signIn(relay))
        XCTAssertTrue(status.contains("502"), status)
    }

    func testAbsoluteForm() throws {
        let made = try XCTUnwrap(ExtensionProxyRelay.absolute(
            Data("HEAD / HTTP/1.1\r\nHost: tailchrome-proxy-auth.invalid\r\nConnection: keep-alive\r\n\r\n".utf8),
            host: "tailchrome-proxy-auth.invalid", port: 80, credentials: ProxyCredentials(username: "u", password: "p")))
        XCTAssertEqual(String(decoding: made, as: UTF8.self),
                       "HEAD http://tailchrome-proxy-auth.invalid/ HTTP/1.1\r\nHost: tailchrome-proxy-auth.invalid\r\n"
                       + "Connection: close\r\nProxy-Authorization: Basic dTpw\r\n\r\n")
        let socket = try XCTUnwrap(ExtensionProxyRelay.absolute(
            Data("GET /ws HTTP/1.1\r\nHost: h:8080\r\nConnection: Upgrade\r\nUpgrade: websocket\r\n\r\n".utf8),
            host: "h", port: 8080, credentials: nil))
        XCTAssertTrue(String(decoding: socket, as: UTF8.self).hasPrefix("GET http://h:8080/ws HTTP/1.1\r\n"))
        XCTAssertTrue(String(decoding: socket, as: UTF8.self).contains("Connection: Upgrade"), "an upgrade keeps its connection")
        XCTAssertTrue(ExtensionProxyRelay.whole(Data("POST / HTTP/1.1\r\nContent-Length: 3\r\n\r\n".utf8), Data("abc".utf8)))
        XCTAssertFalse(ExtensionProxyRelay.whole(Data("POST / HTTP/1.1\r\nContent-Length: 9\r\n\r\n".utf8), Data("abc".utf8)))
    }

    /// A plain http:// page, which WebKit asks for with CONNECT to port 80,
    /// reaches an HTTP proxy as Chrome sends it: the request in absolute
    /// form, signed in after a 407 — how Tailchrome's helper answers its probe.
    func testPlainHTTPGoesToTheProxyInAbsoluteForm() async throws {
        let seen = Counter()
        let proxy = try Server { connection in
            guard let (head, _) = try? await connection.readHead() else { return }
            let text = String(decoding: head, as: UTF8.self)
            seen.add(text.components(separatedBy: "\r\n").first ?? "")
            let signed = text.contains("Proxy-Authorization: Basic " + Data("user:secret".utf8).base64EncodedString())
            let answer = signed
                ? "HTTP/1.1 204 No Content\r\nConnection: close\r\n\r\n"
                : "HTTP/1.1 407 Proxy Authentication Required\r\nProxy-Authenticate: Basic realm=\"Tailchrome\"\r\nContent-Length: 0\r\n\r\n"
            try? await connection.sendAll(Data(answer.utf8))
            connection.cancel()
        }
        try await proxy.start()
        let relay = ExtensionProxyRelay { challenge in
            challenge.realm == "Tailchrome" ? ProxyCredentials(username: "user", password: "secret") : nil
        }
        relay.rules = try ExtensionProxyRules.read(["mode": "pac_script", "pacScript": [
            "data": "function FindProxyForURL(url, host) { return 'PROXY 127.0.0.1:\(proxy.port)'; }", "mandatory": true]])
        let port = try await start(relay)
        defer { relay.stop() }

        let client = NWConnection(to: .hostPort(host: "127.0.0.1", port: .init(rawValue: port)!), using: .tcp)
        defer { client.cancel() }
        try await client.ready(on: .global())
        try await client.sendAll(Data("CONNECT tailchrome-proxy-auth.invalid:80 HTTP/1.1\r\nHost: tailchrome-proxy-auth.invalid:80\r\n\(signIn(relay))\r\n".utf8))
        let (tunnel, _) = try await client.readHead()
        XCTAssertTrue(String(decoding: tunnel, as: UTF8.self).hasPrefix("HTTP/1.1 200"))
        try await client.sendAll(Data("HEAD / HTTP/1.1\r\nHost: tailchrome-proxy-auth.invalid\r\n\r\n".utf8))
        let (answer, _) = try await client.readHead()
        XCTAssertTrue(String(decoding: answer, as: UTF8.self).hasPrefix("HTTP/1.1 204"), String(decoding: answer, as: UTF8.self))
        XCTAssertEqual(seen.all, Array(repeating: "HEAD http://tailchrome-proxy-auth.invalid/ HTTP/1.1", count: 2))
    }

    func testDirectAndSOCKS5() async throws {
        let echo = try await echo()
        // A SOCKS5 server without sign-in that joins every request to echo.
        let socks = try Server { connection in
            guard let hello = try? await connection.readExactly(3), hello == Data([5, 1, 0]) else { return }
            try? await connection.sendAll(Data([5, 0]))
            guard let head = try? await connection.readExactly(5) else { return }
            _ = try? await connection.readExactly(Int(head[4]) + 2)
            let onward = NWConnection(to: .hostPort(host: "127.0.0.1", port: .init(rawValue: echo.port)!), using: .tcp)
            guard (try? await onward.ready(on: .global())) != nil else { return }
            try? await connection.sendAll(Data([5, 0, 0, 1, 127, 0, 0, 1, 0, 0]))
            Task { while let d = try? await connection.receiveSome(), !d.isEmpty { try? await onward.sendAll(d) } }
            while let d = try? await onward.receiveSome(), !d.isEmpty { try? await connection.sendAll(d) }
        }
        try await socks.start()
        let relay = ExtensionProxyRelay { _ in nil }
        relay.rules = try ExtensionProxyRules.read(["mode": "pac_script", "pacScript": ["data": """
            function FindProxyForURL(url, host) {
              return host === "127.0.0.1" ? "DIRECT" : "SOCKS5 127.0.0.1:\(socks.port)";
            }
            """]])
        let port = try await start(relay)
        defer { relay.stop() }
        var (_, back) = try await ping(through: port, to: "127.0.0.1:\(echo.port)", signIn: signIn(relay))
        XCTAssertEqual(back, "ping", "direct")
        (_, back) = try await ping(through: port, to: "somewhere.example:443", signIn: signIn(relay))
        XCTAssertEqual(back, "ping", "through SOCKS5")
    }

    /// 127.0.0.1 is open to every app on this Mac: only Lun, signed in
    /// with the relay's secret, is let through, and a private tab's secret
    /// is told apart so other extensions can be kept from hearing of it.
    func testOnlyLunMayUseTheRelay() async throws {
        let echo = try await echo()
        let proxy = try await signedProxy(to: echo.port, seen: Counter())
        let asked = Counter()
        let relay = ExtensionProxyRelay { challenge in
            asked.add(challenge.inPrivate ? "private" : "ordinary")
            return ProxyCredentials(username: "user", password: "secret")
        }
        relay.rules = try ExtensionProxyRules.read(["mode": "pac_script", "pacScript": [
            "data": "function FindProxyForURL(url, host) { return 'PROXY 127.0.0.1:\(proxy.port)'; }", "mandatory": true]])
        let port = try await start(relay)
        defer { relay.stop() }

        var (status, _) = try await ping(through: port, to: "nas.tail0000.ts.net:443", signIn: "")
        XCTAssertTrue(status.contains("407"), status)
        let stranger = ProxyCredentials(username: ExtensionProxyRelay.username, password: "guess").header + "\r\n"
        (status, _) = try await ping(through: port, to: "nas.tail0000.ts.net:443", signIn: stranger)
        XCTAssertTrue(status.contains("407"), status)
        XCTAssertEqual(asked.all, [], "the extension's proxy is never reached")

        var back: String
        (status, back) = try await ping(through: port, to: "nas.tail0000.ts.net:443", signIn: signIn(relay, private: true))
        XCTAssertEqual(back, "ping")
        XCTAssertEqual(asked.all, ["private"])
        (status, back) = try await ping(through: port, to: "nas.tail0000.ts.net:443", signIn: signIn(relay))
        XCTAssertEqual(back, "ping")
    }

    /// A sign-in isn't handed on when another extension takes the proxy.
    func testSignInsAreForgottenOnHandover() async throws {
        let echo = try await echo()
        let proxy = try await signedProxy(to: echo.port, seen: Counter())
        let asked = Counter()
        let relay = ExtensionProxyRelay { _ in
            asked.add("asked")
            return ProxyCredentials(username: "user", password: "secret")
        }
        relay.rules = try ExtensionProxyRules.read(["mode": "fixed_servers", "rules": [
            "singleProxy": ["scheme": "http", "host": "127.0.0.1", "port": Int(proxy.port)]]])
        let port = try await start(relay)
        defer { relay.stop() }
        _ = try await ping(through: port, to: "a.example:443", signIn: signIn(relay))
        _ = try await ping(through: port, to: "b.example:443", signIn: signIn(relay))
        XCTAssertEqual(asked.all.count, 1)
        relay.forgetSignIns()
        let (_, back) = try await ping(through: port, to: "c.example:443", signIn: signIn(relay))
        XCTAssertEqual(back, "ping")
        XCTAssertEqual(asked.all.count, 2)
    }

    /// A script that never returns is stopped by the clock, its process
    /// with it, and a fresh page answers the next question.
    func testALoopingPACScriptIsStopped() async throws {
        let script = PACScript("""
            function FindProxyForURL(url, host) {
              if (host === "loop") { while (true) {} }
              return "DIRECT";
            }
            """)
        let warm = await script.find(url: "https://a/", host: "a")
        XCTAssertEqual(warm, "DIRECT")
        let first = await script.process
        let started = Date()
        let looped = await script.find(url: "https://loop/", host: "loop")
        XCTAssertNil(looped)
        XCTAssertLessThan(Date().timeIntervalSince(started), PACScript.limit + 0.5)
        if let first {
            try await Task.sleep(nanoseconds: 500_000_000)
            XCTAssertNotEqual(kill(first, 0), 0, "the looping process is gone, not left spinning")
        }
        let after = await script.find(url: "https://a/", host: "a")
        XCTAssertEqual(after, "DIRECT")
        let second = await script.process
        XCTAssertNotNil(first)
        XCTAssertNotEqual(first, second, "the looping page's process was ended")
    }

    /// One that loops as it loads is given up on for good: it would only
    /// loop again at every connection.
    func testAScriptThatLoopsAsItLoadsIsGivenUpOn() async throws {
        let script = PACScript("while (true) {}\nfunction FindProxyForURL() { return \"DIRECT\"; }")
        let started = Date()
        let first = await script.find(url: "https://a/", host: "a")
        XCTAssertNil(first)
        let second = await script.find(url: "https://a/", host: "a")
        XCTAssertNil(second)
        XCTAssertLessThan(Date().timeIntervalSince(started), PACScript.limit * 2 + 1)
    }

    /// A lookup that hangs is given up on at the answer's deadline, however
    /// often the script asks.
    func testASlowLookupIsGivenUpOn() async throws {
        let script = PACScript("""
            function FindProxyForURL(url, host) {
              for (var i = 0; i < 5; i++) { if (dnsResolve("slow.example")) return "PROXY a:1"; }
              return "DIRECT";
            }
            """)
        script.lookUp = { _ in Thread.sleep(forTimeInterval: 10); return "10.0.0.1" }
        let started = Date()
        let answer = await script.find(url: "https://a/", host: "a")
        XCTAssertEqual(answer, "DIRECT")
        // Room for a slow Mac to start the script's process (CI took 1.2 s),
        // and still far short of one lookup's 10.
        XCTAssertLessThan(Date().timeIntervalSince(started), PACScript.limit + 4)
    }

    /// dnsResolve still answers, from Lun, across the process line.
    func testALookupIsAnsweredFromLun() async throws {
        let script = PACScript("function FindProxyForURL(url, host) { return String(dnsResolve(host)); }")
        script.lookUp = { $0 == "known.example" ? "10.1.2.3" : nil }
        let known = await script.find(url: "https://known.example/", host: "known.example")
        XCTAssertEqual(known, "10.1.2.3")
        let unknown = await script.find(url: "https://nope.example/", host: "nope.example")
        XCTAssertEqual(unknown, "null")
    }

    /// The script runs in a web content process, not in Lun, and its page
    /// can't fetch, frame or navigate anywhere.
    func testThePACScriptRunsApartAndReachesNothing() async throws {
        let script = PACScript("""
            function FindProxyForURL(url, host) {
              var reached = [];
              try { var x = new XMLHttpRequest(); x.open("GET", "http://127.0.0.1:9/", false); x.send(); reached.push("xhr"); } catch (e) {}
              try { if (typeof importScripts === "function") { importScripts("http://127.0.0.1:9/x.js"); reached.push("import"); } } catch (e) {}
              return reached.length ? "PROXY leaked:1" : "DIRECT; " + location.href;
            }
            """)
        let answer = await script.find(url: "https://a/", host: "a")
        XCTAssertEqual(answer, "DIRECT; about:blank")
        let process = await script.process
        XCTAssertNotNil(process)
        XCTAssertNotEqual(process, getpid())
    }

    /// Anything bigger than 1 MB is refused as it is set.
    func testABigPACScriptIsRefused() {
        let big = "function FindProxyForURL() { return \"DIRECT\"; }\n" + String(repeating: " ", count: PACScript.largest)
        XCTAssertThrowsError(try ExtensionProxyRules.read(["mode": "pac_script", "pacScript": ["data": big]]))
        XCTAssertNoThrow(try ExtensionProxyRules.read(["mode": "pac_script", "pacScript": ["data": "function FindProxyForURL() { return \"DIRECT\"; }"]]))
        let address = "data:application/x-ns-proxy-autoconfig;base64," + String(repeating: "A", count: PACScript.largest * 2)
        XCTAssertThrowsError(try ExtensionProxyRules.read(["mode": "pac_script", "pacScript": ["url": address]]))
    }

    /// An extension's proxy is followed only once its user was told about
    /// it: "proxy" among what they said yes to. One added before Lun
    /// asked has its setting kept and is asked about first.
    func testAProxyIsFollowedOnlyOnceItWasAllowed() {
        let before = Installed(id: "a", name: "A", version: "1", enabled: true, fromStore: true, permissions: ["proxy", "site:<all_urls>"])
        let after = Installed(id: "b", name: "B", version: "1", enabled: true, fromStore: true, permissions: ["proxy", "search:proxy"])
        XCTAssertFalse(BrowserProxy.allowed(before))
        XCTAssertTrue(BrowserProxy.allowed(after))
    }

    /// A private tab's sign-in to a proxy is kept apart from an ordinary
    /// tab's.
    func testSignInsAreKeptApartForPrivateTabs() {
        XCTAssertNotEqual(ExtensionProxyRelay.signInKey("p.example", 8080, inPrivate: true),
                          ExtensionProxyRelay.signInKey("p.example", 8080, inPrivate: false))
        XCTAssertEqual(ExtensionProxyRelay.signInKey("P.example", 8080, inPrivate: false),
                       ExtensionProxyRelay.signInKey("p.example", 8080, inPrivate: false))
    }

    // MARK: - who holds the proxy

    /// Chrome gives the proxy to the extension installed last of those that
    /// set one; one switched off, not allowed, or holding a value that can't
    /// be followed doesn't count.
    @MainActor
    func testTheLastInstalledOfThoseThatSetAProxyHoldsIt() throws {
        guard #available(macOS 15.4, *) else { throw XCTSkip("extensions need macOS 15.4") }
        let fixed: [String: Any] = ["mode": "fixed_servers", "rules": ["singleProxy": ["host": "p.example", "port": 8080]]]
        func item(_ id: String, enabled: Bool = true, allowed: Bool = true) -> Installed {
            Installed(id: id, name: id, version: "1", enabled: enabled, fromStore: true,
                      permissions: allowed ? ["proxy", "search:proxy"] : ["proxy"])
        }
        let set: [String: [String: Any]] = [
            "a": ["proxy.settings": fixed], "b": ["proxy.settings": fixed], "off": ["proxy.settings": fixed],
            "unasked": ["proxy.settings": fixed], "system": ["proxy.settings": ["mode": "system"]],
        ]
        let settings = { (id: String) in set[id] ?? [:] }
        XCTAssertEqual(BrowserProxy.controller(among: [item("a"), item("b"), item("none")], settings: settings), "b")
        XCTAssertEqual(BrowserProxy.controller(among: [item("a"), item("off", enabled: false)], settings: settings), "a")
        XCTAssertEqual(BrowserProxy.controller(among: [item("a"), item("unasked", allowed: false)], settings: settings), "a")
        XCTAssertEqual(BrowserProxy.controller(among: [item("a"), item("system")], settings: settings), "a")
        XCTAssertNil(BrowserProxy.controller(among: [item("none"), item("system")], settings: settings))
    }

    func testLevelOfControlIsAsChromeSaysIt() {
        XCTAssertEqual(BrowserProxy.levelOfControl(set: true, by: "a", typed: true, holder: "a"), "not_controllable")
        XCTAssertEqual(BrowserProxy.levelOfControl(set: true, by: "a", typed: false, holder: "b"), "controlled_by_other_extensions")
        XCTAssertEqual(BrowserProxy.levelOfControl(set: true, by: "a", typed: false, holder: "a"), "controlled_by_this_extension")
        XCTAssertEqual(BrowserProxy.levelOfControl(set: false, by: "a", typed: false, holder: nil), "controllable_by_this_extension")
    }

    /// While an extension holds the proxy every store is pointed at the
    /// relay, a private tab's only when the extension is let into them, and
    /// letting go takes the relay away.
    @MainActor
    func testStoresFollowTheRelayAndPrivateTabsOnlyWhenAllowed() async throws {
        TestWorld.enter()
        let suite = "ExtensionProxyTests.\(UUID())"
        let defaults = MemoryDefaults.named(suite)
        defer { defaults.removePersistentDomain(forName: suite) }
        let proxy = BrowserProxy(defaults: defaults, password: "", keep: { _ in }, forget: {})
        let store = WKWebsiteDataStore(forIdentifier: UUID())
        let shy = WKWebsiteDataStore.nonPersistent()
        proxy.attach(store)
        proxy.attach(shy, private: true)
        XCTAssertNil(proxy.effective())

        let fixed = ["mode": "fixed_servers", "rules": ["singleProxy": ["host": "p.example", "port": 8080]]] as NSDictionary
        proxy.follow("a", value: fixed, goesPrivate: false, name: "A") { _ in nil }
        // Pointed somewhere at once, before the relay listens: never direct.
        XCTAssertEqual(store.proxyConfigurations.count, 1)
        XCTAssertTrue(shy.proxyConfigurations.isEmpty, "not let into private tabs")
        XCTAssertNil(proxy.effective(private: true))
        for _ in 0..<50 where proxy.relayListening == nil { try await Task.sleep(for: .milliseconds(100)) }
        XCTAssertNotNil(proxy.relayListening)
        XCTAssertEqual(store.proxyConfigurations.count, 1)

        proxy.follow("a", value: fixed, goesPrivate: true, name: "A") { _ in nil }
        XCTAssertEqual(shy.proxyConfigurations.count, 1)

        proxy.follow(nil, value: nil, goesPrivate: false, name: nil) { _ in nil }
        XCTAssertNil(proxy.relayListening)
        XCTAssertTrue(store.proxyConfigurations.isEmpty)
        XCTAssertTrue(shy.proxyConfigurations.isEmpty)
        XCTAssertNil(proxy.extensionInControl)
    }

    func testTheSecretIsComparedWhole() {
        XCTAssertTrue(ExtensionProxyRelay.same("abc", "abc"))
        XCTAssertFalse(ExtensionProxyRelay.same("abc", "abd"))
        XCTAssertFalse(ExtensionProxyRelay.same("abc", "abcd"))
    }
}
