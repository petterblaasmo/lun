import AppKit
import SwiftUI
import XCTest
@testable import Search

/// A page held by a Wi-Fi sign-in (#508), drawn light and dark in a
/// borderless window far off every screen: the question it used to ask, and
/// the page that says to sign in now. LUN_PICTURES keeps the pictures. Every
/// name and site here is made up.
@MainActor
final class CaptivePortalDrawnTests: XCTestCase {
    private var windows: [NSWindow] = []

    override class func setUp() {
        TestWorld.enter()
        super.setUp()
    }

    override func tearDown() async throws {
        for window in windows { window.contentView = nil; window.close() }
        windows.removeAll()
        try await super.tearDown()
    }

    private func draw<V: View>(_ view: V, size: NSSize, dark: Bool, name: String) async throws -> NSBitmapImageRep {
        _ = NSApplication.shared
        let host = NSHostingView(rootView: view.frame(width: size.width, height: size.height).background(Palette.ground))
        let window = NSWindow(contentRect: NSRect(origin: NSPoint(x: -20_000, y: -20_000), size: size),
                              styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        window.contentView = host
        window.orderFrontRegardless()
        windows.append(window)
        try await Task.sleep(for: .milliseconds(450))
        host.layoutSubtreeIfNeeded()
        let rep = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
        host.cacheDisplay(in: host.bounds, to: rep)
        if let folder = ProcessInfo.processInfo.environment["LUN_PICTURES"],
           let png = rep.representation(using: .png, properties: [:]) {
            try png.write(to: URL(fileURLWithPath: folder).appendingPathComponent("\(name)-\(dark ? "dark" : "light").png"))
        }
        return rep
    }

    private func heldTab() -> Search.Tab {
        let tab = Search.Tab()
        tab.failed(at: URL(string: "https://news.example/"))
        tab.failureCode = NSURLErrorServerCertificateUntrusted
        return tab
    }

    func testTheHeldPageSaysToSignInWhereTheQuestionWas() async throws {
        let size = NSSize(width: 720, height: 520)
        for dark in [false, true] {
            // Before: every site asked this, behind the café's gateway.
            let question = Question("news.example can't prove who it is",
                                    detail: "Its certificate isn't trusted by this Mac. Someone could be reading what you send. Continue only if you know why it looks like this.",
                                    confirm: "Continue Anyway", cancel: "Go Back", destructive: true, returnCancels: true)
            let before = try await draw(QuestionCard(question: question), size: size, dark: dark, name: "captive-before")

            // After: the page says the Wi-Fi wants a sign-in, and where.
            let tab = heldTab()
            let after = try await draw(Trouble(message: "The certificate for this server is invalid.", tab: tab,
                                               signIn: URL(string: "http://gateway.example/login"), retry: {}),
                                       size: size, dark: dark, name: "captive-after")
            XCTAssertEqual(before.pixelsWide, after.pixelsWide)
            XCTAssertNotEqual(before.tiffRepresentation, after.tiffRepresentation, dark ? "dark" : "light")
        }
    }
}
