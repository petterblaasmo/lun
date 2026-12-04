import AppKit
import XCTest
@testable import Search

/// What a second Lun hands to the one that has its folder (Handover.swift):
/// only web addresses and files it was really given, and only when there is
/// an app to give them to.
final class HandoverTests: XCTestCase {
    private let app = URL(fileURLWithPath: "/Applications/Lun.app", isDirectory: true)

    func testOnlyWebAddressesAndFilesAreHandedOn() throws {
        let given = [
            "https://example.com/a?b=c", "HTTP://example.org/", "file:///Users/someone/page.html",
            "mailto:someone@example.com", "javascript:alert(1)", "lun://settings", "ftp://example.com/",
            "https:///no-host", "data:text/html,hi",
        ].compactMap(URL.init(string:))
        let plan = try XCTUnwrap(Handover.plan(given, to: app))
        XCTAssertEqual(plan.urls.map(\.absoluteString),
                       ["https://example.com/a?b=c", "HTTP://example.org/", "file:///Users/someone/page.html"])
        XCTAssertEqual(plan.app, app)
    }

    func testNothingToHandOnOrNobodyToHandItToIsNoHandover() {
        XCTAssertNil(Handover.plan([], to: app), "a plain launch only brings the other forward")
        XCTAssertNil(Handover.plan([URL(string: "mailto:a@example.com")!], to: app))
        XCTAssertNil(Handover.plan([URL(string: "https://example.com")!], to: nil), "no app to hand it to")
    }

    /// The launch's events, as LaunchServices sends them: a link each, or
    /// the files in a list, or one bare.
    func testTheLaunchsEventsAreCollected() {
        let collector = Handover.Collector()
        XCTAssertFalse(collector.heard)

        let link = NSAppleEventDescriptor(eventClass: AEEventClass(kInternetEventClass), eventID: AEEventID(kAEGetURL),
                                          targetDescriptor: nil, returnID: AEReturnID(kAutoGenerateReturnID),
                                          transactionID: AETransactionID(kAnyTransactionID))
        link.setParam(NSAppleEventDescriptor(string: "https://example.com/x"), forKeyword: AEKeyword(keyDirectObject))
        collector.getURL(link, reply: NSAppleEventDescriptor.null())

        let files = NSAppleEventDescriptor.list()
        files.insert(NSAppleEventDescriptor(fileURL: URL(fileURLWithPath: "/tmp/a.html")), at: 0)
        files.insert(NSAppleEventDescriptor(fileURL: URL(fileURLWithPath: "/tmp/b.html")), at: 0)
        let open = NSAppleEventDescriptor(eventClass: AEEventClass(kCoreEventClass), eventID: AEEventID(kAEOpenDocuments),
                                          targetDescriptor: nil, returnID: AEReturnID(kAutoGenerateReturnID),
                                          transactionID: AETransactionID(kAnyTransactionID))
        open.setParam(files, forKeyword: AEKeyword(keyDirectObject))
        collector.openDocuments(open, reply: NSAppleEventDescriptor.null())

        let one = NSAppleEventDescriptor(eventClass: AEEventClass(kCoreEventClass), eventID: AEEventID(kAEOpenDocuments),
                                         targetDescriptor: nil, returnID: AEReturnID(kAutoGenerateReturnID),
                                         transactionID: AETransactionID(kAnyTransactionID))
        one.setParam(NSAppleEventDescriptor(fileURL: URL(fileURLWithPath: "/tmp/c.html")), forKeyword: AEKeyword(keyDirectObject))
        collector.openDocuments(one, reply: NSAppleEventDescriptor.null())

        XCTAssertTrue(collector.heard)
        XCTAssertEqual(collector.urls.map(\.path).filter { $0.hasSuffix(".html") }.map { ($0 as NSString).lastPathComponent },
                       ["a.html", "b.html", "c.html"])
        XCTAssertEqual(collector.urls.first?.absoluteString, "https://example.com/x")
    }
}
