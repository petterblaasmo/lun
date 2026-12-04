import AppKit
import CoreImage
import SwiftUI
import XCTest
@testable import Search

/// File › Share… › QR Code (#530): the code reads back as the address, the
/// picker lists it after the Mac's own, and the popover is drawn light and
/// dark in a borderless window far off every screen. LUN_PICTURES keeps the
/// pictures.
@MainActor
final class LinkCodeTests: XCTestCase {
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

    private func read(_ image: CGImage) -> String? {
        let detector = CIDetector(ofType: CIDetectorTypeQRCode, context: nil, options: [CIDetectorAccuracy: CIDetectorAccuracyHigh])
        return (detector?.features(in: CIImage(cgImage: image)).first as? CIQRCodeFeature)?.messageString
    }

    func testTheCodeReadsBackAsTheAddress() throws {
        let url = try XCTUnwrap(URL(string: "https://docs.fjell.example/deploying?from=share#regions"))
        let code = try XCTUnwrap(LinkCode.image(for: url))
        XCTAssertEqual(read(code), url.absoluteString)
        // Whole pixels a module, at least the popover's size at 2x.
        XCTAssertGreaterThanOrEqual(code.width, Int(LinkCode.side))
        XCTAssertEqual(code.width, code.height)
    }

    func testAnAddressTooLongForACodeHasNone() throws {
        let url = try XCTUnwrap(URL(string: "https://example.com/?q=" + String(repeating: "a", count: 4_000)))
        XCTAssertNil(LinkCode.image(for: url))
    }

    func testThePickerOffersQRCodeAfterTheMacsOwn() throws {
        let url = try XCTUnwrap(URL(string: "https://ord.example"))
        let picker = NSSharingServicePicker(items: [url])
        let mail = NSSharingService(title: "Mail", image: NSImage(), alternateImage: nil) {}
        let offered = LinkCode.offer.sharingServicePicker(picker, sharingServicesForItems: [url], proposedSharingServices: [mail])
        XCTAssertEqual(offered.map(\.title), ["Mail", "QR Code"])
        // Text alone has no address to make a code of.
        XCTAssertEqual(LinkCode.offer.sharingServicePicker(picker, sharingServicesForItems: ["words"], proposedSharingServices: [mail]).map(\.title), ["Mail"])
    }

    func testThePopoverIsDrawn() async throws {
        _ = NSApplication.shared
        let url = try XCTUnwrap(URL(string: "https://docs.fjell.example/deploying"))
        for dark in [false, true] {
            let host = NSHostingView(rootView: LinkCode(url: url).background(Palette.ground))
            let size = host.fittingSize
            let window = NSWindow(contentRect: NSRect(x: -20_000, y: -20_000, width: size.width, height: size.height),
                                  styleMask: .borderless, backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
            window.contentView = host
            window.orderFrontRegardless()
            windows.append(window)
            try await Task.sleep(for: .milliseconds(500))
            host.layoutSubtreeIfNeeded()
            let rep = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
            host.cacheDisplay(in: host.bounds, to: rep)
            if let folder = ProcessInfo.processInfo.environment["LUN_PICTURES"],
               let png = rep.representation(using: .png, properties: [:]) {
                try png.write(to: URL(fileURLWithPath: folder).appendingPathComponent("share-qr-\(dark ? "dark" : "light").png"))
            }
            XCTAssertFalse(NSScreen.screens.contains { $0.frame.intersects(window.frame) }, "never on a screen")
            // What was drawn reads back too: the camera's view of it.
            let drawn = try XCTUnwrap(rep.cgImage)
            XCTAssertEqual(read(drawn), url.absoluteString, "\(dark ? "dark" : "light"): the drawn code reads")
        }
    }
}
