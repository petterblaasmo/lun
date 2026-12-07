import AppKit
import XCTest
@testable import Search

/// Gmail pinned in several profiles: each declares its own icon, with its
/// own unread count drawn in, and each tab wears its own (#1234). The one
/// kept for the page was the last any profile declared, and it went to all.
@MainActor
final class IconPerProfileTests: XCTestCase {
    override class func setUp() {
        TestWorld.enter()
        super.setUp()
    }

    func testEachTabWearsWhatItsOwnPageDeclared() async throws {
        _ = NSApplication.shared
        // The shared one: it is what a tab falls back on (Tab.adoptIcon).
        let icons = Favicons.shared
        let inbox = try XCTUnwrap(URL(string: "https://mail.google.com/mail/u/0/#inbox"))
        let site = try XCTUnwrap(Favicons.site(inbox)), page = Favicons.page(inbox), dark = Favicons.dark
        let work = Tab(bench: true), home = Tab(bench: true)
        for tab in [work, home] { tab.restore(url: inbox, title: "Inbox") }

        try await icons.download([icon(.systemRed)], site: site, page: page, dark: dark, shy: false, for: work)
        try await icons.download([icon(.systemBlue)], site: site, page: page, dark: dark, shy: false, for: home)
        // What the column does as an icon arrives for the site (Favicons.arrived).
        for tab in [work, home] { tab.adoptIcon() }

        let red = try XCTUnwrap(work.icon), blue = try XCTUnwrap(home.icon)
        XCTAssertFalse(red === blue, "one profile's count stays its own")
        XCTAssertTrue(work.declared === red)
        XCTAssertEqual(colour(of: red), "red")
        XCTAssertEqual(colour(of: blue), "blue")

        // On another page of the site it wears what is kept for that page.
        work.restore(url: try XCTUnwrap(URL(string: "https://mail.google.com/mail/u/1/")), title: "Other")
        XCTAssertNil(work.declared)
    }

    /// A 32-point square of one colour, as a data address.
    private func icon(_ colour: NSColor) throws -> URL {
        let rep = try XCTUnwrap(NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 32, pixelsHigh: 32,
                                                 bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true,
                                                 isPlanar: false, colorSpaceName: .deviceRGB,
                                                 bytesPerRow: 0, bitsPerPixel: 0))
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        colour.setFill()
        NSRect(x: 0, y: 0, width: 32, height: 32).fill()
        NSGraphicsContext.restoreGraphicsState()
        let png = try XCTUnwrap(rep.representation(using: .png, properties: [:]))
        return try XCTUnwrap(URL(string: "data:image/png;base64," + png.base64EncodedString()))
    }

    /// Whether the middle of an image is mostly red or mostly blue.
    private func colour(of image: NSImage) -> String {
        guard let tiff = image.tiffRepresentation, let rep = NSBitmapImageRep(data: tiff),
              let middle = rep.colorAt(x: rep.pixelsWide / 2, y: rep.pixelsHigh / 2)?.usingColorSpace(.deviceRGB)
        else { return "none" }
        return middle.redComponent > middle.blueComponent ? "red" : "blue"
    }
}
