import AppKit
import CryptoKit
import Foundation
import Security
import XCTest
@testable import Search

@available(macOS 15.4, *)
@MainActor
final class ExtensionUpdateTests: XCTestCase {
    override class func setUp() {
        TestWorld.enter()
        super.setUp()
    }

    func testUpdatePermissionDefersWithoutWindowAndReturnCancelsRetry() async throws {
        _ = NSApplication.shared
        let extensions = Extensions.shared
        XCTAssertNil(extensions.answerForTests)
        XCTAssertFalse(NSApp.windows.contains { $0.isVisible && $0.canBecomeMain })
        let deferred = await extensions.ask(install: "Synthetic update", wants: ["Read history"], icon: nil, updating: true)
        XCTAssertFalse(deferred)

        let window = NSWindow(contentRect: NSRect(x: -20000, y: -20000, width: 600, height: 400),
                              styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.orderBack(nil)
        defer { window.close() }
        let retry = Task { await extensions.ask(install: "Synthetic update", wants: ["Read history"], icon: nil, updating: true) }
        for _ in 0..<100 {
            if window.attachedSheet != nil { break }
            try await Task.sleep(for: .milliseconds(20))
        }
        let sheet = try XCTUnwrap(window.attachedSheet as? QuestionSheet)
        XCTAssertEqual(sheet.question.cancel, "Cancel")
        XCTAssertEqual(sheet.question.confirm, "Add Extension")
        XCTAssertTrue(sheet.question.returnCancels, "Return must cancel the update")
        // Return, as the keyboard sends it.
        sheet.sendEvent(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
                                         windowNumber: sheet.windowNumber, context: nil, characters: "\r",
                                         charactersIgnoringModifiers: "\r", isARepeat: false, keyCode: 36)!)
        let accepted = await retry.value
        XCTAssertFalse(accepted)
    }

    func testRecentStartupStillSchedulesLaterChecks() throws {
        _ = NSApplication.shared
        let extensions = Extensions.shared
        XCTAssertTrue(extensions.installed.isEmpty, "This test must never update real extensions")
        guard extensions.installed.isEmpty else { return }
        let key = Extensions.checkedKey
        let kept = [key, Extensions.retryKey, Extensions.failuresKey].map { ($0, Store.settings.object(forKey: $0)) }
        defer {
            for (name, value) in kept {
                if let value { Store.settings.set(value, forKey: name) } else { Store.settings.removeObject(forKey: name) }
            }
        }
        Store.settings.removeObject(forKey: Extensions.retryKey)
        Store.settings.removeObject(forKey: Extensions.failuresKey)
        let recent = Date()
        Store.settings.set(recent, forKey: key)
        extensions.checkForUpdates()
        let timer = try XCTUnwrap(extensions.updateClock)
        XCTAssertTrue(timer.isValid)
        XCTAssertEqual(timer.timeInterval, 3600)
        XCTAssertEqual(Store.settings.object(forKey: key) as? Date, recent)
        extensions.checkForUpdates()
        XCTAssertTrue(extensions.updateClock === timer)

        // Fire the real timer after a simulated day asleep, without waiting a day.
        Store.settings.set(Date().addingTimeInterval(-86400), forKey: key)
        timer.fire()
        let checked = try XCTUnwrap(Store.settings.object(forKey: key) as? Date)
        XCTAssertLessThan(abs(checked.timeIntervalSinceNow), 2)
        timer.fire()
        XCTAssertEqual(Store.settings.object(forKey: key) as? Date, checked)
        XCTAssertTrue(timer.isValid)
    }

    func testFailedCheckRetriesSoonerThenBacksOffToADay() {
        XCTAssertEqual(Extensions.retryDelay(failures: 1), 3600)
        XCTAssertEqual(Extensions.retryDelay(failures: 2), 7200)
        XCTAssertEqual(Extensions.retryDelay(failures: 3), 4 * 3600)
        XCTAssertEqual(Extensions.retryDelay(failures: 5), 16 * 3600)
        XCTAssertEqual(Extensions.retryDelay(failures: 6), Extensions.checkEvery)
        XCTAssertEqual(Extensions.retryDelay(failures: 40), Extensions.checkEvery)

        let now = Date()
        // A day after the last check that worked, and not before.
        XCTAssertTrue(Extensions.updateDue(checked: nil, retry: nil, now: now))
        XCTAssertFalse(Extensions.updateDue(checked: now.addingTimeInterval(-3600), retry: nil, now: now))
        XCTAssertTrue(Extensions.updateDue(checked: now.addingTimeInterval(-21 * 3600), retry: nil, now: now))
        // After a failure the planned retry decides, whatever the last good check:
        // an hour on, the hourly tick (up to five minutes early against it) runs it.
        let recent = now.addingTimeInterval(-60)
        XCTAssertFalse(Extensions.updateDue(checked: recent, retry: now.addingTimeInterval(3600), now: now))
        XCTAssertTrue(Extensions.updateDue(checked: recent, retry: now.addingTimeInterval(3600), now: now.addingTimeInterval(3600 - 30)))
        XCTAssertFalse(Extensions.updateDue(checked: .distantPast, retry: now.addingTimeInterval(7200), now: now.addingTimeInterval(3600)))
    }

    func testOnlyAHigherNumberIsNewer() {
        for (version, installed, newer) in [
            ("1.1", "1.0", true), ("1.0", "1.1", false), ("1.0", "1.0", false),
            // Number by number, not letter by letter.
            ("1.10", "1.9", true), ("1.9", "1.10", false), ("2026.11.0", "2026.9.30", true),
            // A part left out is 0.
            ("1.2.0", "1.2", false), ("1.2", "1.2.0.0", false), ("1.2.0.1", "1.2", true), ("2", "1.99.99", true),
            ("1.02", "1.2", false),
            // Not a version, and one installed that named none.
            ("", "1.0", false), ("1.1-beta", "1.0", false), ("1..2", "1.0", false), ("-2", "1", false), ("1.0", "?", true),
        ] {
            XCTAssertEqual(Extensions.newer(version, than: installed), newer, "\(version) after \(installed)")
        }
    }

    /// A zip of an extension of this version, signed with `key`.
    private func package(_ version: String, _ key: (secret: SecKey, spki: [UInt8])) throws -> Data {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("newer-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let inside = folder.appendingPathComponent("in", isDirectory: true), zip = folder.appendingPathComponent("x.zip")
        try FileManager.default.createDirectory(at: inside, withIntermediateDirectories: true)
        try Data(#"{"manifest_version": 3, "name": "Newer", "version": "\#(version)"}"#.utf8)
            .write(to: inside.appendingPathComponent("manifest.json"))
        let ditto = Process()
        ditto.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
        ditto.arguments = ["-c", "-k", inside.path, zip.path]
        try ditto.run()
        ditto.waitUntilExit()
        let id = Array(SHA256.hash(data: Data(key.spki)).prefix(16))
        return try TestCrx.crx(Data(contentsOf: zip), secret: key.secret, spki: key.spki, crxID: id)
    }

    /// A store that offers an older version, or hands one over whatever it
    /// said, doesn't take an extension back.
    func testAnOlderVersionIsNeverTakenIn() async throws {
        _ = NSApplication.shared
        let extensions = Extensions.shared
        let made = try TestCrx.key()
        let key = (secret: made.0, spki: made.1)
        let id = TestCrx.id(of: key.spki)
        await extensions.installForTests(crx: try package("1.10", key), id: id)
        defer { extensions.remove(id) }
        func item() throws -> Installed { try XCTUnwrap(extensions.installed.first { $0.id == id }) }
        XCTAssertEqual(try item().version, "1.10")

        ProxyNetwork.testProtocols = [StoreProtocol.self]
        defer { ProxyNetwork.testProtocols = []; StoreProtocol.package = Data() }

        StoreProtocol.offer("1.9", try package("1.9", key))
        var answered = await extensions.update(try item())
        XCTAssertTrue(answered, "an answer, not a failure to try again soon")
        XCTAssertEqual(StoreProtocol.fetched, 0, "not even fetched")
        XCTAssertEqual(try item().version, "1.10")

        StoreProtocol.offer("2.0", try package("1.9", key))
        answered = await extensions.update(try item())
        XCTAssertTrue(answered)
        XCTAssertEqual(StoreProtocol.fetched, 1)
        XCTAssertEqual(try item().version, "1.10", "what came is older than what it was said to be")
        XCTAssertNil(try item().heldUpdate)
        let manifest = try String(contentsOf: extensions.package(id).appendingPathComponent("manifest.json"), encoding: .utf8)
        XCTAssertTrue(manifest.contains("1.10"), manifest)

        StoreProtocol.offer("1.11", try package("1.11", key))
        answered = await extensions.update(try item())
        XCTAssertTrue(answered)
        XCTAssertEqual(try item().version, "1.11", "a newer one is taken as before")
    }

    func testPendingUpdateIsNotStartedTwiceAndFailureAllowsRetry() async {
        _ = NSApplication.shared
        let extensions = Extensions.shared
        let item = Installed(id: "aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa", name: "Synthetic update",
                             version: "1", enabled: false, fromStore: true, permissions: [])
        let started = expectation(description: "First update requested")
        let response = UpdateResponse()
        URLProtocol.registerClass(UpdateProtocol.self)
        // The update is fetched through Proxy.swift's session now, so that it
        // can go through a proxy; a session made from a configuration sees
        // only the classes that configuration names, not the registered ones.
        ProxyNetwork.testProtocols = [UpdateProtocol.self]
        UpdateProtocol.response = response
        defer {
            URLProtocol.unregisterClass(UpdateProtocol.self)
            ProxyNetwork.testProtocols = []
            UpdateProtocol.response = nil
        }
        response.started = started
        let first = Task { await extensions.update(item) }
        await fulfillment(of: [started], timeout: 5)
        await extensions.update(item)
        XCTAssertEqual(response.count, 1, "A pending request must not be duplicated")
        response.fail()
        let firstAnswered = await first.value
        XCTAssertFalse(firstAnswered, "A check with no answer is a failure, to be tried again soon")

        let retried = expectation(description: "Failed update can be retried")
        response.started = retried
        let retry = Task { await extensions.update(item) }
        await fulfillment(of: [retried], timeout: 5)
        XCTAssertEqual(response.count, 2)
        await retry.value
    }
}

private final class UpdateResponse {
    private let lock = NSLock()
    private var requests: [URLProtocol] = []
    private var nextStart: XCTestExpectation?
    var started: XCTestExpectation? {
        get { lock.withLock { nextStart } }
        set { lock.withLock { nextStart = newValue } }
    }
    var count: Int { lock.withLock { requests.count } }
    func receive(_ request: URLProtocol) {
        let (count, signal) = lock.withLock {
            requests.append(request)
            let signal = nextStart
            nextStart = nil
            return (requests.count, signal)
        }
        if count > 1 {
            request.client?.urlProtocol(request, didFailWithError: URLError(.notConnectedToInternet))
        }
        signal?.fulfill()
    }
    func fail() {
        let request = lock.withLock { requests.first }
        if let request { request.client?.urlProtocol(request, didFailWithError: URLError(.notConnectedToInternet)) }
    }
}

private final class UpdateProtocol: URLProtocol {
    static var response: UpdateResponse?
    override class func canInit(with request: URLRequest) -> Bool {
        request.url?.host == "clients2.google.com"
    }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() { Self.response?.receive(self) }
    override func stopLoading() {}
}

/// The Web Store, offering one version and handing over one package.
private final class StoreProtocol: URLProtocol {
    static var version = "", package = Data(), fetched = 0
    static func offer(_ version: String, _ package: Data) {
        (self.version, self.package, fetched) = (version, package, 0)
    }
    override class func canInit(with request: URLRequest) -> Bool {
        request.url?.host == "clients2.google.com"
    }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        guard let url = request.url else { return }
        var body = Data(#"<?xml version="1.0"?><gupdate><app status="ok"><updatecheck status="ok" version="\#(Self.version)"/></app></gupdate>"#.utf8)
        if url.query?.contains("response=redirect") == true {
            Self.fetched += 1
            body = Self.package
        }
        client?.urlProtocol(self, didReceive: HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: body)
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
}
