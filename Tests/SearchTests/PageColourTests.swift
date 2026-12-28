import AppKit
import Combine
import Metal
import SwiftUI
import XCTest
@testable import Search

/// The address bar above the page in the page's colour (#1701): off unless
/// asked for, readable on any colour, read from the page's own top, kept
/// from one page to the next, and each tab's its own.
@MainActor
final class PageColourTests: XCTestCase {
    private var browser: Browser?
    private var window: NSWindow?
    private var server: LocalPageServer?
    private var restore: (() -> Void)?

    override class func setUp() {
        TestWorld.enter()
        super.setUp()
    }

    override func tearDown() async throws {
        window?.contentView = nil
        window?.close()
        browser?.closeAll()
        server?.stop()
        restore?()
        (window, browser, server, restore) = (nil, nil, nil, nil)
        try await super.tearDown()
    }

    // MARK: the choice

    func testOffUnlessAskedForAndKept() {
        let key = "address.pageColour"
        let was = Store.settings.object(forKey: key)
        defer { Store.settings.set(was, forKey: key) }
        Store.settings.removeObject(forKey: key)
        let prefs = Preferences()
        XCTAssertFalse(prefs.pageColourAddress)
        prefs.pageColourAddress = true
        XCTAssertTrue(Preferences().pageColourAddress)
        XCTAssertTrue(SettingsFile.keys.contains(key))
        XCTAssertTrue(SettingsIndex.find("page colour").contains { $0.id == "address.shown" })
    }

    // MARK: the ink

    /// Every colour in steps of 15, the mid-tones where neither black nor
    /// white has much to spare among them: the address, its path and the
    /// buttons, at rest and on a button's ground, as eight bits have them.
    func testEverythingInTheRowReadsOnAnyColour() {
        var worst = (contrast: 21.0, what: "")
        let steps = stride(from: 0.0, through: 255, by: 15).map { $0 / 255 }
        for red in steps {
            for green in steps {
                for blue in steps {
                    let page = PageColour(red: red, green: green, blue: blue)
                    let row = RowInk(on: page)
                    for (place, ground) in [("rest", page), ("hover", page.under(row.hover)), ("chosen", page.under(row.wash))] {
                        for (name, shade) in [("ink", row.ink), ("muted", row.muted)] {
                            let contrast = rounded(ground.under(shade)).contrast(rounded(ground))
                            if contrast < worst.contrast { worst = (contrast, "\(name), \(place), \(page)") }
                        }
                    }
                }
            }
        }
        XCTAssertGreaterThanOrEqual(worst.contrast, 4.5, worst.what)
    }

    func testOnWhiteAndBlackTheRowIsAsItWas() {
        let white = RowInk(on: PageColour(red: 1, green: 1, blue: 1))
        XCTAssertEqual(white.ink, .init(black: true, alpha: 0.91))
        XCTAssertEqual(white.muted, .init(black: true, alpha: 0.647))
        XCTAssertEqual(white.hover, .init(black: true, alpha: 0.04))
        let black = RowInk(on: PageColour(red: 0.05, green: 0.05, blue: 0.05))
        XCTAssertEqual(black.ink, .init(black: false, alpha: 0.93))
        XCTAssertEqual(black.muted, .init(black: false, alpha: 0.5955))
    }

    private func rounded(_ c: PageColour) -> PageColour {
        func eight(_ v: Double) -> Double { (v * 255).rounded() / 255 }
        return PageColour(red: eight(c.red), green: eight(c.green), blue: eight(c.blue))
    }

    // MARK: the strip

    func testTheStripsColourIsWhatMostOfItIs() throws {
        // A header with a logo and links in it.
        let header = try strip { x in x < 12 || (60..<70).contains(x) ? (255, 255, 255) : (20, 24, 40) }
        XCTAssertEqual(PageColour.common(in: header), PageColour(red: 20 / 255, green: 24 / 255, blue: 40 / 255))
        // A gradient, or a photograph: no one colour is the page's.
        let gradient = try strip { x in (UInt8(x * 2), UInt8(255 - x * 2), 90) }
        XCTAssertNil(PageColour.common(in: gradient))
    }

    private func strip(_ colour: (Int) -> (UInt8, UInt8, UInt8)) throws -> CGImage {
        let (w, h) = (96, 2)
        var pixels: [UInt8] = []
        for _ in 0..<h { for x in 0..<w { let c = colour(x); pixels += [c.0, c.1, c.2, 255] } }
        let data = try XCTUnwrap(CGDataProvider(data: Data(pixels) as CFData))
        return try XCTUnwrap(CGImage(width: w, height: h, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: w * 4,
                                     space: try XCTUnwrap(CGColorSpace(name: CGColorSpace.sRGB)),
                                     bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
                                     provider: data, decode: nil, shouldInterpolate: false, intent: .defaultIntent))
    }

    // MARK: the page

    private let dark = PageColour(red: 0, green: 0, blue: 0)
    private let red = PageColour(red: 1, green: 0, blue: 0)

    /// The header's colour rather than the page's ground, and from one page
    /// to the next never none in between: that was the flash.
    func testARowKeepsItsColourUntilTheNextPageHasOne() async throws {
        let tab = try page(on: true)
        try await go(tab, "/dark", until: dark)
        XCTAssertLessThanOrEqual(tab.tint.pictures, 3, "a picture as it draws and one as it is done, no more")
        var seen: [PageColour?] = []
        let watch = tab.tint.$colour.sink { seen.append($0) }
        defer { watch.cancel() }
        try await go(tab, "/red", until: red)
        try await Task.sleep(for: .milliseconds(500))
        XCTAssertEqual(seen, [dark, red])
        // Lun's own words in the page's place are on the window's ground.
        tab.failure = "The page didn't load"
        XCTAssertNil(tab.tint.colour)
    }

    func testNoPicturesAreTakenWhileItIsOff() async throws {
        let tab = try page(on: false)
        tab.go(to: URL(string: "http://127.0.0.1:\(server!.port)/dark")!)
        try await until("the page came") { tab.title == "dark" && tab.built?.isLoading == false }
        try await Task.sleep(for: .milliseconds(500))
        XCTAssertEqual(tab.tint.pictures, 0)
        XCTAssertNil(tab.tint.colour)
        // Turned on, the page in front is read without going anywhere.
        Shared.prefs.pageColourAddress = true
        tab.tint.refresh(tab.built)
        try await until("its colour") { tab.tint.colour == self.dark }
    }

    /// The row drawn: the page's colour to its edges, nothing under it or
    /// along its foot, and the window's own ground with the choice off.
    func testTheRowIsDrawnInTheColour() async throws {
        let tab = try page(on: true)
        try await go(tab, "/red", until: red)
        for scheme in [NSAppearance.Name.aqua, .darkAqua] {
            let on = try await row(scheme)
            for y in [2, on.pixelsHigh / 2, on.pixelsHigh - 1] {
                let c = try XCTUnwrap(on.colorAt(x: 3, y: y)?.usingColorSpace(.sRGB))
                XCTAssertGreaterThan(c.redComponent, 0.9, "\(scheme.rawValue) \(y)")
                // The picture is in the screen's own space, whose red has some
                // green in it as sRGB; the window's greys have as much of each.
                XCTAssertLessThan(c.greenComponent, 0.25, "\(scheme.rawValue) \(y)")
            }
            Shared.prefs.pageColourAddress = false
            let off = try await row(scheme)
            let c = try XCTUnwrap(off.colorAt(x: 3, y: off.pixelsHigh / 2)?.usingColorSpace(.sRGB))
            XCTAssertEqual(c.redComponent, c.greenComponent, accuracy: 0.02, "the window's grey")
            Shared.prefs.pageColourAddress = true
        }
    }

    // MARK: the corners

    /// The row and the page one surface, put together as the window server
    /// does it: the page's top corners were round under the row, and the
    /// window's ground showed in them as two notches (#1701). The window is
    /// laid out before the page comes, as it is in the app: that is when the
    /// card's word for square corners missed the page.
    func testNoGroundShowsBetweenTheRowAndThePage() async throws {
        guard MTLCreateSystemDefaultDevice() != nil else { throw XCTSkip("nothing to put the layers together with") }
        for (scheme, side) in [(NSAppearance.Name.aqua, SidebarPosition.left), (.darkAqua, .right)] {
            let whole = try await wholeWindow(scheme, side: side)
            let tab = try XCTUnwrap(whole.browser.active)
            try await go(tab, "/red", until: red)
            whole.browser.editing = false
            try await Task.sleep(for: .milliseconds(600))
            XCTAssertTrue(tab.web.window === whole.window, "the page is in the window")
            // The page is drawn by a process of its own, which a runner's
            // graphics may leave out of the picture: its colour stands in for
            // it, in its own view and cut as it is.
            let stand = CALayer()
            stand.frame = tab.web.bounds
            stand.backgroundColor = CGColor(srgbRed: 1, green: 0, blue: 0, alpha: 1)
            stand.zPosition = 1000
            tab.web.layer?.addSublayer(stand)
            let picture = try whole.picture(tab)
            // Four points in from each side of the page, from two above its
            // top to its corner's end: red, all of it.
            for (name, xs) in [("left", 1..<5), ("right", picture.width - 5..<picture.width - 1)] {
                for x in xs {
                    for y in -2..<Int(Metrics.cardRadius) {
                        let c = picture.at(x, y)
                        XCTAssertTrue(c.r > 0.85 && c.g < 0.1 && c.b < 0.1, "\(scheme.rawValue), \(name): \(x), \(y) is \(c)")
                    }
                }
            }
            // No line across, either: the page's own edge was one.
            for y in -1...1 {
                let c = picture.at(picture.width / 2, y)
                XCTAssertTrue(c.r > 0.98 && c.g < 0.02, "\(scheme.rawValue): across at \(y) is \(c)")
            }
            // Off, the page has the corners the card says, as before.
            Shared.prefs.pageColourAddress = false
            try await Task.sleep(for: .milliseconds(600))
            XCTAssertFalse(slots(in: whole.host).contains { $0.joined })
            Shared.prefs.pageColourAddress = true
        }
    }

    /// A page that comes to the stage later, the second of a pair, is told
    /// as the first was.
    func testEverySlotIsToldAsItIsMade() {
        for card in [true, false] { everySlotIsTold(card: card) }
    }

    private func everySlotIsTold(card: Bool) {
        let stage = PaneStage(frame: NSRect(x: 0, y: 0, width: 800, height: 600))
        stage.corner = 8
        stage.joined = true
        // The card's own word comes before there is a page, or not at all.
        if card { stage.clip(card: nil, corner: 8, squareTop: true) }
        let tabs = [Search.Tab(), Search.Tab()]
        stage.show([tabs[0]], split: nil, focused: tabs[0].id)
        stage.show(tabs, split: nil, focused: tabs[0].id)
        stage.layoutSubtreeIfNeeded()
        let made = slots(in: stage)
        XCTAssertEqual(made.count, 2)
        for slot in made {
            slot.layoutSubtreeIfNeeded()
            XCTAssertEqual(slot.layer?.maskedCorners, [.layerMinXMinYCorner, .layerMaxXMinYCorner], "card \(card)")
        }
        stage.joined = false
        stage.layoutSubtreeIfNeeded()
        for slot in made {
            slot.layoutSubtreeIfNeeded()
            // The card's word stands on its own, for the second page too.
            XCTAssertEqual(slot.layer?.maskedCorners.rawValue, card ? 3 : 15, "as the card has it, card \(card)")
        }
    }

    private func slots(in view: NSView) -> [StageView] {
        (view as? StageView).map { [$0] } ?? view.subviews.flatMap(slots)
    }

    /// Left where it is put: AppKit brings a titled window back on screen.
    private final class FarWindow: NSWindow {
        override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }
    }

    /// A window's pixels in points from its page's top left.
    private struct Pixels {
        let image: NSBitmapImageRep
        let page: CGRect
        let scale: CGFloat
        var width: Int { Int(page.width) }

        func at(_ x: Int, _ y: Int) -> (r: Double, g: Double, b: Double) {
            var c = [Int](repeating: 0, count: 4)
            image.getPixel(&c, atX: Int((page.minX + CGFloat(x)) * scale), y: Int((page.minY + CGFloat(y)) * scale))
            return (Double(c[0]) / 255, Double(c[1]) / 255, Double(c[2]) / 255)
        }
    }

    @MainActor
    private struct Whole {
        let browser: Browser
        let window: NSWindow
        let host: NSView

        func picture(_ tab: Search.Tab) throws -> Pixels {
            let scale: CGFloat = 2
            let layer = try XCTUnwrap(host.layer)
            let image = try XCTUnwrap(LayerPicture.composited(layer, scale: scale))
            // Drawn again in a form of its own, whatever the picture's is.
            let rep = try XCTUnwrap(NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: image.width, pixelsHigh: image.height,
                                                     bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                                     colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
            let context = try XCTUnwrap(NSGraphicsContext(bitmapImageRep: rep)).cgContext
            context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
            let web = tab.web
            var page = web.convert(web.bounds, to: host)
            if !host.isFlipped { page.origin.y = host.bounds.height - page.maxY }
            return Pixels(image: rep, page: page, scale: scale)
        }
    }

    private func wholeWindow(_ scheme: NSAppearance.Name, side: SidebarPosition) async throws -> Whole {
        window?.contentView = nil
        window?.close()
        browser?.closeAll()
        server?.stop()
        restore?()
        _ = try page(on: true)
        window?.contentView = nil
        window?.close()
        let prefs = Shared.prefs
        let was = (prefs.sidePosition, prefs.cards, prefs.bookmarksBar)
        let before = restore
        restore = { (prefs.sidePosition, prefs.cards, prefs.bookmarksBar) = was; before?() }
        (prefs.sidePosition, prefs.cards, prefs.bookmarksBar) = (side, true, false)
        let browser = try XCTUnwrap(browser)
        (browser.folded, browser.welcoming) = (false, false)
        let window = FarWindow(contentRect: NSRect(x: -20_000, y: -20_000, width: 1000, height: 560),
                               styleMask: [.titled, .closable, .resizable, .fullSizeContentView], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.ignoresMouseEvents = true
        window.appearance = NSAppearance(named: scheme)
        let host = NSHostingView(rootView: ContentView(browser: browser))
        window.contentView = host
        browser.window = window
        window.orderBack(nil)
        window.setFrameOrigin(NSPoint(x: -20_000, y: -20_000))
        XCTAssertFalse(NSScreen.screens.contains { $0.frame.intersects(window.frame) }, "never on a screen")
        self.window = window
        try await Task.sleep(for: .milliseconds(700))
        return Whole(browser: browser, window: window, host: host)
    }

    private func row(_ scheme: NSAppearance.Name) async throws -> NSBitmapImageRep {
        let browser = try XCTUnwrap(browser)
        let host = NSHostingView(rootView: Toolbar(browser: browser, prefs: browser.prefs,
                                                       tints: browser.prefs.pageColourAddress).frame(width: 600, height: Toolbar.height))
        let window = NSWindow(contentRect: NSRect(x: -20_000, y: -20_000, width: 600, height: Toolbar.height),
                              styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.appearance = NSAppearance(named: scheme)
        window.contentView = host
        window.orderFrontRegardless()
        defer { window.contentView = nil; window.close() }
        try await Task.sleep(for: .milliseconds(400))
        let rep = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
        host.cacheDisplay(in: host.bounds, to: rep)
        return rep
    }

    private func page(on: Bool) throws -> Search.Tab {
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.prohibited)
        let prefs = Shared.prefs
        let was = (prefs.defaultSidebar, prefs.addressLine, prefs.addressPlace, prefs.pageColourAddress, prefs.glass)
        restore = { (prefs.defaultSidebar, prefs.addressLine, prefs.addressPlace, prefs.pageColourAddress, prefs.glass) = was }
        (prefs.defaultSidebar, prefs.addressLine, prefs.addressPlace, prefs.pageColourAddress, prefs.glass) = (true, true, .page, on, false)
        func body(_ name: String, _ header: String) -> LocalPageServer.Page {
            .init(type: "text/html", body: """
                <!doctype html><title>\(name)</title><style>body{margin:0;background:white}header{height:60px;background:\(header)}</style><header></header>
                """)
        }
        server = try LocalPageServer(["/dark": body("dark", "#000"), "/red": body("red", "#f00")])
        let browser = Browser(record: WindowRecord())
        self.browser = browser
        browser.newTab()
        let tab = try XCTUnwrap(browser.active)
        let window = NSWindow(contentRect: NSRect(x: -20_000, y: -20_000, width: 800, height: 600),
                              styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        let web = tab.web
        web.frame = NSRect(x: 0, y: 0, width: 800, height: 600)
        window.contentView?.addSubview(web)
        window.orderFrontRegardless()
        self.window = window
        return tab
    }

    private func go(_ tab: Search.Tab, _ path: String, until colour: PageColour) async throws {
        tab.go(to: URL(string: "http://127.0.0.1:\(server!.port)\(path)")!)
        try await until("\(path)'s colour") { tab.tint.colour == colour && tab.built?.isLoading == false }
    }

    private func until(_ what: String, _ met: () -> Bool) async throws {
        let end = ContinuousClock.now + .seconds(15)
        while !met(), ContinuousClock.now < end { try await Task.sleep(for: .milliseconds(20)) }
        XCTAssertTrue(met(), what)
    }
}
