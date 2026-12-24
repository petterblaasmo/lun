import AppKit
import Darwin
import Foundation
import XCTest
@testable import Search

final class AddressTests: XCTestCase {
    func testExistingPathsKeepTheirLiteralNames() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }

        for name in ["report.pdf", "résumé #1? 100%.html"] {
            let file = folder.appendingPathComponent(name)
            try Data("local file".utf8).write(to: file)
            let url = try XCTUnwrap(Address.file(from: " \(file.path)\n"))
            XCTAssertNil(Address.url(from: file.path), "Suggestions and text drops must not resolve paths")
            XCTAssertTrue(url.isFileURL)
            XCTAssertEqual(url.path, file.path)
            XCTAssertNil(url.query)
            XCTAssertNil(url.fragment)
            XCTAssertEqual(Address.url(from: url.absoluteString), url)
        }
        XCTAssertNil(Address.file(from: folder.path))
        XCTAssertNil(Address.file(from: folder.appendingPathComponent("missing.pdf").path))
    }

    /// What a site is sent is what the link says: only characters an address
    /// can't hold are escaped, never the escapes already there.
    func testALinkKeepsItsEscapes() {
        for (text, sent) in [
            ("https://a.no/u?e=x%40y.no&t=a%2Bb==", "https://a.no/u?e=x%40y.no&t=a%2Bb=="),
            ("https://a.no/u?t=a|b&e=x%40y.no", "https://a.no/u?t=a%7Cb&e=x%40y.no"),
            ("https://a.no/u?t=[a]{b}&e=x%40y.no", "https://a.no/u?t=%5Ba%5D%7Bb%7D&e=x%40y.no"),
            ("https://a.no/p%2Fq|r?e=x%40y.no", "https://a.no/p%2Fq%7Cr?e=x%40y.no"),
            ("https://a.no/u?e=x%40y.no \n", "https://a.no/u?e=x%40y.no"),
            ("https://a.no/u?e=x%40\ny.no", "https://a.no/u?e=x%40y.no"),
            ("https://a.no/u?p=100%&e=x%40y.no", "https://a.no/u?p=100%25&e=x%40y.no"),
            ("https://a.no/u?n=ø&e=x%40y.no", "https://a.no/u?n=%C3%B8&e=x%40y.no"),
            ("https://a.no/u#/r?y=%20 z#b", "https://a.no/u#/r?y=%20%20z%23b"),
            ("https://a.no", "https://a.no"),
            ("mailto:a%40b@c.no", "mailto:a%40b@c.no"),
        ] {
            XCTAssertEqual(Address.link(text)?.absoluteString, sent, text)
        }
        // A host in its own letters is still turned into the one DNS knows.
        XCTAssertEqual(Address.link("https://blåbær.no/a?e=%40|")?.host(), URL(string: "https://blåbær.no/")?.host())
        XCTAssertNil(Address.link(""))
    }

    func testPastedAndImportedLinksKeepTheirEscapes() {
        let text = "https://a.no/u?t=a|b&e=x%40y.no", sent = "https://a.no/u?t=a%7Cb&e=x%40y.no"
        XCTAssertEqual(Address.url(from: text)?.absoluteString, sent)
        XCTAssertEqual(Address.url(from: "a.no/u?t=a|b&e=x%40y.no")?.absoluteString, sent)
        XCTAssertEqual(BookmarksFile.parse("<DL><p><DT><A HREF=\"\(text)\">A</A></DL>").first?.url, sent)
    }

    func testHomeRelativePath() throws {
        let home = FileManager.default.homeDirectoryForCurrentUser.path + "/"
        let file = #filePath
        try XCTSkipUnless(file.hasPrefix(home), "Checkout is outside the home directory")
        let url = try XCTUnwrap(Address.file(from: "~/" + file.dropFirst(home.count)))
        XCTAssertEqual(url.path, file)
    }

    func testOnlyRegularFilesAreAccepted() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appendingPathComponent("regular.txt")
        try Data("text".utf8).write(to: file)
        let pipe = folder.appendingPathComponent("pipe")
        XCTAssertEqual(mkfifo(pipe.path, 0o600), 0)
        let link = folder.appendingPathComponent("link")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: file)
        for path in [folder.path, pipe.path, link.path, "/dev/zero", "/dev/random",
                     "/" + file.path, folder.appendingPathComponent("missing").path] {
            XCTAssertNil(Address.file(from: path), path)
        }
        try FileManager.default.removeItem(at: file)
        XCTAssertNil(Address.file(from: link.path), "A broken link is not a regular file either")
    }

    func testAddressesAndSearchPhrasesKeepTheirMeaning() {
        XCTAssertEqual(Address.url(from: "example.com")?.absoluteString, "https://example.com")
        XCTAssertEqual(Address.url(from: "localhost:3000/test")?.absoluteString, "http://localhost:3000/test")
        XCTAssertEqual(Address.url(from: "https://example.com/a?q=b#c")?.absoluteString, "https://example.com/a?q=b#c")
        for text in ["", "two words", "./report.pdf", "person@example.com", "javascript:alert(1)"] {
            XCTAssertNil(Address.url(from: text), text)
            XCTAssertNil(Address.file(from: text), text)
        }
    }

    func testCopyingAWholeSimplifiedAddressUsesTheFullURL() {
        let page = URL(string: "https://example.com/article?q=one#part")!
        let shown = Address.editable(page)
        XCTAssertEqual(shown, "example.com/article?q=one#part")
        XCTAssertEqual(Address.copied(shown, selection: NSRange(location: 0, length: (shown as NSString).length), from: page),
                       page.absoluteString)
        XCTAssertNil(Address.copied(shown, selection: NSRange(location: 0, length: 11), from: page),
                     "A partial selection keeps native copy behavior")
        XCTAssertNil(Address.copied("search words", selection: NSRange(location: 0, length: 12), from: page),
                     "Typed text is not an address to expand")

        let home = URL(string: "https://example.com/")!
        XCTAssertEqual(Address.editable(home), "example.com")
        XCTAssertEqual(Address.copied("example.com", selection: NSRange(location: 0, length: 11), from: home),
                       home.absoluteString)
    }

    func testLocalHostnamesIgnoreCase() {
        let addresses = [
            "LOCALHOST:3000/Status?item=ABC#Top",
            "Dev.LocalHost:3000/Dashboard",
            "Printer.LOCAL:8080/Status",
        ]
        for address in addresses {
            XCTAssertEqual(Address.url(from: address)?.absoluteString, "http://" + address)
        }
        XCTAssertEqual(Address.url(from: "https://LOCALHOST:3000")?.absoluteString, "https://LOCALHOST:3000")
        XCTAssertEqual(Address.url(from: "Example.COM/Status")?.absoluteString, "https://Example.COM/Status")
    }

    /// What the field shows for a tab's address, sent as it is, goes back
    /// to the same page: the port, the query, the fragment and plain http
    /// are all still in it.
    func testAnAddressShownForEditingGoesBackToTheSamePage() throws {
        for page in ["https://example.com/path?q=two+words#part", "http://127.0.0.1:8767/images.html",
                     "http://example.com/page", "https://example.com:8443/", "https://example.com/",
                     "https://www.youtube.com/watch?v=abc123&t=42s", "http://192.168.1.20/admin?tab=2"] {
            let url = try XCTUnwrap(URL(string: page))
            let shown = Address.editable(url)
            let back = try XCTUnwrap(Address.url(from: shown), shown).absoluteString
            XCTAssertTrue(back == page || back + "/" == page, "\(page) shown as \(shown) went to \(back)")
        }
        XCTAssertEqual(Address.editable(try XCTUnwrap(URL(string: "https://example.com/"))), "example.com")
        XCTAssertTrue(Address.editable(try XCTUnwrap(URL(string: "http://127.0.0.1:8767/images.html"))).contains(":8767"))
        XCTAssertTrue(Address.editable(try XCTUnwrap(URL(string: "https://example.com/path?q=1#part"))).hasSuffix("/path?q=1#part"))
    }
}

@MainActor
final class FileDestinationTests: XCTestCase {
    override class func setUp() {
        TestWorld.enter()
        super.setUp()
    }

    func testOnlyCommittedDestinationsResolvePathsAndSiteSearchKeepsPrecedence() throws {
        _ = NSApplication.shared
        let browser = Browser(record: WindowRecord())
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).html")
        try Data("fixture".utf8).write(to: file)
        defer { try? FileManager.default.removeItem(at: file) }

        browser.typed = file.path
        XCTAssertNil(browser.ending)
        XCTAssertFalse(browser.offers.contains { $0.url.isFileURL })
        XCTAssertEqual(browser.destination(for: file.path), file)
        XCTAssertEqual(browser.destination(for: file.absoluteString), file)
        XCTAssertEqual(browser.destination(for: "/dev/zero"), browser.searchURL(for: "/dev/zero"))

        let site = SearchSite(name: "Fixture", host: "example.test", template: "https://example.test/?q=%s")
        browser.siteChip = site
        XCTAssertEqual(browser.fieldDestination(for: file.path), site.url(for: file.path))
        browser.siteChip = nil
        try FileManager.default.removeItem(at: file)
        XCTAssertEqual(browser.destination(for: file.path), browser.searchURL(for: file.path))
    }
    /// #1473: vnc://, ssh:// and other apps' links typed in the field go to
    /// the app that opens them, not to a search; only with an app to take
    /// them, and never Search's own schemes or a script.
    func testAnotherAppsSchemeTypedGoesToThatApp() {
        let someApp = URL(fileURLWithPath: "/System/Applications/Utilities/Screen Sharing.app")
        let anApp: (URL) -> URL? = { _ in someApp }
        XCTAssertEqual(Address.otherApp(from: "vnc://192.168.1.20", opener: anApp)?.absoluteString, "vnc://192.168.1.20")
        XCTAssertEqual(Address.otherApp(from: " ssh://me@box.local ", opener: anApp)?.absoluteString, "ssh://me@box.local")
        XCTAssertNil(Address.otherApp(from: "vnc://host", opener: { _ in nil }), "no app takes it: searched, as before")
        for mine in ["https://example.com", "http://a.b", "file:///tmp", "search://settings", "javascript://x%0Aalert(1)", "about://blank"] {
            XCTAssertNil(Address.otherApp(from: mine, opener: anApp), mine)
        }
        XCTAssertNil(Address.otherApp(from: "vnc host", opener: anApp))
        XCTAssertNil(Address.otherApp(from: "what is vnc://", opener: anApp))
        XCTAssertNil(Address.otherApp(from: "1abc://x", opener: anApp))
        XCTAssertNil(Address.url(from: "vnc://192.168.1.20"), "the window itself still doesn't load it")
    }
}
