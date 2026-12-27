import AppKit
import WebKit
import XCTest
@testable import Search

/// What a test of downloads needs: a window's browser that saves to a folder
/// of its own, a local server, and a page to ask from. Nothing of it is on a
/// screen.
@MainActor
final class DownloadWorld {
    let browser: Browser
    let fixture: LocalDownloadServer
    let folder: URL
    private let window: NSWindow

    /// Call `TestWorld.enter()` first, in the class's own setUp.
    init() throws {
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.prohibited)
        fixture = try LocalDownloadServer()
        browser = Browser(record: WindowRecord())
        browser.loot.forgetAll()
        folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("Lun-downloads-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        browser.prefs.downloads = folder
        browser.prefs.asksWhereToSave = false
        window = NSWindow(contentRect: NSRect(x: -20000, y: -20000, width: 700, height: 680),
                          styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        browser.window = window
    }

    func close() async {
        for entry in browser.fetches.entries { browser.cancelDownload(entry) }
        try? await wait { self.browser.fetches.entries.isEmpty && self.browser.downloading.isEmpty }
        browser.downloadsHanging = false
        fixture.stop()
        browser.parked = [:]
        browser.closeAll()
        browser.loot.forgetAll()
        window.close()
        try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: folder.path)
        try? FileManager.default.removeItem(at: folder)
    }

    /// The fixture's page in a tab of its own, a private one or not.
    func page(shy: Bool = false) async throws -> Search.Tab {
        let blank = URL(string: "about:blank")!
        if shy { browser.openShy(blank) } else { browser.open(blank, foreground: true) }
        let tab = try XCTUnwrap(browser.active)
        XCTAssertEqual(tab.shy, shy)
        window.contentView = tab.web
        tab.go(to: fixture.url("/page"))
        try await wait { tab.committed == self.fixture.url("/page") && !tab.loading }
        return tab
    }

    /// Asked for as a page's own link is, its row in the list if it has one.
    @discardableResult
    func start(_ path: String, in tab: Search.Tab) async -> FetchEntry? {
        let request = URLRequest(url: fixture.url(path))
        let download: WKDownload = await withCheckedContinuation { done in
            tab.web.startDownload(using: request) { download in
                // WebKit wants its delegate before this returns.
                self.browser.keep(download, from: tab.web)
                done.resume(returning: download)
            }
        }
        return browser.fetches.entry(for: download)
    }

    /// A link on the page, clicked: asked for by hand, as far as Lun knows.
    func click(_ path: String, in tab: Search.Tab) async throws {
        try await run("""
        const link = document.createElement('a')
        link.href = '\(path)'
        document.body.append(link)
        link.click()
        link.remove()
        """, in: tab)
    }

    func run(_ script: String, in tab: Search.Tab) async throws {
        _ = try await tab.web.callAsyncJavaScript(script, arguments: [:], in: nil, contentWorld: .page)
    }

    /// Nothing coming in, and nothing of it waiting to be asked for again.
    var quiet: Bool { browser.downloading.isEmpty && browser.fetches.entries.isEmpty }

    var saved: [String] {
        ((try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? [])
            .map(\.precomposedStringWithCanonicalMapping).sorted()
    }

    func size(_ name: String) -> Int? {
        try? FileManager.default.attributesOfItem(atPath: folder.appendingPathComponent(name).path)[.size] as? Int
    }

    func wait(_ what: String = "the downloads", file: StaticString = #filePath, line: UInt = #line,
              _ condition: @MainActor () -> Bool) async throws {
        let end = Date().addingTimeInterval(ProcessInfo.processInfo.environment["CI"] == "true" ? 60 : 15)
        while Date() < end {
            if condition() { return }
            try await Task.sleep(for: .milliseconds(10))
        }
        let rows = browser.fetches.entries.map { "\($0.name): \($0.state), \($0.errorDescription ?? "no error")" }
        XCTFail("waited in vain for \(what); rows: \(rows); saved: \(saved)", file: file, line: line)
        throw CancellationError()
    }
}
