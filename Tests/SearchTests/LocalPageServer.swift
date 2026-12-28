import Darwin
import Foundation

/// A loopback-only HTTP origin serving a fixed table of pages, for tests that
/// need a page and its neighbours on a real http address. Anything not in
/// the table is a 404 page, as a real site's would be.
final class LocalPageServer {
    struct Page {
        var status = "200 OK"
        var type: String
        var body: String
        var withoutLength = false
        /// Nothing comes after this many bytes of the body, and the
        /// connection stays open until whoever asked hangs up.
        var stallsAt: Int?
        /// Given to the first ask alone; after it, a 404 page: an address
        /// that has expired, or the answer to a form.
        var once = false
        /// The connection is dropped after this many bytes of the body, or
        /// kept waiting there for `holds` seconds first.
        var breaksOff: Int?
        var holds: TimeInterval = 0
        /// The answer waits for a word of the test's: a page on its way.
        var beforeHeaders: DispatchSemaphore?
        /// The Authorization header it takes; anything else is asked who it
        /// is, for this realm (Basic).
        var authorization: String?
        var realm = "Fjord staging"

        /// A made-up name and password as that header has them.
        static func basic(_ user: String, _ password: String) -> String {
            "Basic " + Data("\(user):\(password)".utf8).base64EncodedString()
        }
        /// More of the answer's headers: a redirect's Location.
        var headers: [String: String] = [:]
    }

    private let socket: Int32
    private let source: DispatchSourceRead
    private let lock = NSLock()
    private var hungUpOn: Set<String> = []
    private var asked: [String] = []
    private var heads: [String: String] = [:]
    private var sentBodies: [String: Int] = [:]
    private var names: [String] = []
    private var stopped = false
    private let pages: [String: Page]
    let port: UInt16

    private let acceptQueue = DispatchQueue(label: "search.page-fixture.accept")
    private let clientsQueue = DispatchQueue(label: "search.page-fixture.clients", attributes: .concurrent)

    init(_ pages: [String: Page]) throws {
        self.pages = pages
        let server = Darwin.socket(AF_INET, SOCK_STREAM, 0)
        guard server >= 0 else { throw Self.failure("socket") }
        socket = server

        var reuse: Int32 = 1
        _ = withUnsafePointer(to: &reuse) {
            setsockopt(server, SOL_SOCKET, SO_REUSEADDR, $0, socklen_t(MemoryLayout<Int32>.size))
        }
        var address = sockaddr_in()
        address.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        address.sin_family = sa_family_t(AF_INET)
        address.sin_port = 0
        address.sin_addr = in_addr(s_addr: inet_addr("127.0.0.1"))
        let bound = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                Darwin.bind(server, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        guard bound == 0, Darwin.listen(server, 8) == 0 else {
            Darwin.close(server)
            throw Self.failure("bind/listen")
        }
        var actual = sockaddr_in()
        var length = socklen_t(MemoryLayout<sockaddr_in>.size)
        let named = withUnsafeMutablePointer(to: &actual) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { getsockname(server, $0, &length) }
        }
        guard named == 0 else {
            Darwin.close(server)
            throw Self.failure("getsockname")
        }
        port = UInt16(bigEndian: actual.sin_port)

        source = DispatchSource.makeReadSource(fileDescriptor: server, queue: acceptQueue)
        source.setEventHandler { [weak self] in self?.acceptOne() }
        source.resume()
    }

    deinit { stop() }

    func url(_ path: String) -> URL {
        URL(string: "http://127.0.0.1:\(port)\(path)")!
    }

    /// Every path asked for, in order.
    var requests: [String] {
        lock.lock()
        defer { lock.unlock() }
        return asked
    }

    /// Every Authorization header sent here, in order.
    var authorizations: [String] {
        lock.lock()
        defer { lock.unlock() }
        return names
    }

    /// A header the last ask for `path` came with; nil without it.
    func header(_ name: String, of path: String) -> String? {
        lock.lock()
        defer { lock.unlock() }
        let prefix = name.lowercased() + ":"
        return heads[path]?.components(separatedBy: "\r\n").dropFirst().first {
            $0.lowercased().hasPrefix(prefix)
        }.map { String($0.dropFirst(prefix.count)).trimmingCharacters(in: .whitespaces) }
    }

    func bytesSent(_ path: String) -> Int {
        lock.lock()
        defer { lock.unlock() }
        return sentBodies[path] ?? 0
    }

    /// Whether whoever asked for a page that stalls has hung up on it.
    func hungUp(_ path: String) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return hungUpOn.contains(path)
    }

    func stop() {
        lock.lock()
        let first = !stopped
        stopped = true
        lock.unlock()
        guard first else { return }
        source.cancel()
        shutdown(socket, SHUT_RDWR)
        Darwin.close(socket)
    }

    private func acceptOne() {
        let client = Darwin.accept(socket, nil, nil)
        guard client >= 0 else { return }
        var noSignal: Int32 = 1
        _ = withUnsafePointer(to: &noSignal) {
            setsockopt(client, SOL_SOCKET, SO_NOSIGPIPE, $0, socklen_t(MemoryLayout<Int32>.size))
        }
        var timeout = timeval(tv_sec: 5, tv_usec: 0)
        _ = withUnsafePointer(to: &timeout) {
            setsockopt(client, SOL_SOCKET, SO_RCVTIMEO, $0, socklen_t(MemoryLayout<timeval>.size))
        }
        clientsQueue.async { [weak self] in self?.serve(client) }
    }

    private func serve(_ client: Int32) {
        defer { Darwin.close(client) }
        var data = Data()
        var buffer = [UInt8](repeating: 0, count: 4096)
        while data.count < 64 * 1024, data.range(of: Data("\r\n\r\n".utf8)) == nil {
            let count = recv(client, &buffer, buffer.count, 0)
            guard count > 0 else { return }
            data.append(contentsOf: buffer.prefix(count))
        }
        guard let header = String(data: data, encoding: .utf8),
              let target = header.components(separatedBy: "\r\n").first?.split(separator: " ").dropFirst().first
        else { return }
        let path = URLComponents(string: "http://fixture\(target)")?.path ?? String(target)
        // A form's body too: closing on bytes not read cuts the answer off.
        let length = header.components(separatedBy: "\r\n")
            .first { $0.lowercased().hasPrefix("content-length:") }
            .flatMap { Int($0.dropFirst(15).trimmingCharacters(in: .whitespaces)) } ?? 0
        let start = data.range(of: Data("\r\n\r\n".utf8))?.upperBound ?? data.count
        while data.count - start < length {
            let count = recv(client, &buffer, buffer.count, 0)
            guard count > 0 else { return }
            data.append(contentsOf: buffer.prefix(count))
        }
        let name = header.components(separatedBy: "\r\n")
            .first { $0.lowercased().hasPrefix("authorization:") }
            .map { $0.dropFirst(14).trimmingCharacters(in: .whitespaces) }
        lock.lock()
        let again = asked.contains(path)
        asked.append(path)
        if let name { names.append(name) }
        heads[path] = header
        lock.unlock()

        let page = pages[path].flatMap { $0.once && again ? nil : $0 } ?? Page(status: "404 Not Found", type: "text/html",
                                       body: "<!doctype html><title>Not found</title><p>Nothing here</p>")
        _ = page.beforeHeaders?.wait(timeout: .now() + 15)
        if let wanted = page.authorization, name != wanted {
            _ = send(client, Data(("HTTP/1.1 401 Unauthorized\r\nWWW-Authenticate: Basic realm=\"\(page.realm)\"\r\n"
                + "Content-Length: 0\r\nConnection: close\r\n\r\n").utf8))
            return
        }
        let body = Data(page.body.utf8)
        let head = "HTTP/1.1 \(page.status)\r\n"
            + "Content-Type: \(page.type)\r\n"
            + page.headers.map { "\($0.key): \($0.value)\r\n" }.joined()
            + (page.withoutLength ? "" : "Content-Length: \(body.count)\r\n")
            + "Connection: close\r\n\r\n"
        guard send(client, Data(head.utf8)) else { return }
        if let part = page.breaksOff {
            guard send(client, body.prefix(part)) else { return }
            Thread.sleep(forTimeInterval: page.holds)
            return
        }
        guard let part = page.stallsAt else {
            _ = send(client, body)
            return
        }
        // Hung up on in the middle of it, or after all of it.
        guard !send(client, body.prefix(part), of: path) || hangsUp(client) else { return }
        lock.lock()
        hungUpOn.insert(path)
        lock.unlock()
    }

    /// Waits for the other end to hang up; false once the server stops.
    private func hangsUp(_ client: Int32) -> Bool {
        var byte: UInt8 = 0
        while true {
            let count = recv(client, &byte, 1, 0)
            if count == 0 || (count < 0 && ![EAGAIN, EINTR].contains(errno)) { return true }
            lock.lock()
            let over = stopped
            lock.unlock()
            if over { return false }
        }
    }

    /// `path`: the page whose body this is, to be counted.
    private func send(_ client: Int32, _ data: Data, of path: String? = nil) -> Bool {
        data.withUnsafeBytes { raw in
            guard let base = raw.baseAddress else { return true }
            var sent = 0
            while sent < raw.count {
                let count = Darwin.send(client, base.advanced(by: sent), raw.count - sent, 0)
                guard count > 0 else { return false }
                sent += count
                guard let path else { continue }
                lock.lock()
                sentBodies[path] = sent
                lock.unlock()
            }
            return true
        }
    }

    private static func failure(_ operation: String) -> NSError {
        NSError(domain: NSPOSIXErrorDomain, code: Int(errno), userInfo: [NSLocalizedDescriptionKey: "\(operation) failed"])
    }
}
