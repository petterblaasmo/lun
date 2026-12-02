import AppKit
import LunIcon
import XCTest
@testable import Search

/// Settings › Appearance › App icon (AppIcons.swift, Sources/LunIcon): every
/// icon draws at both ends of its sizes, the small ones are the l, the pixel
/// icons sample the word as the gallery does, Romfarge follows the space,
/// each picture is drawn once, and the choice is kept and put in the Dock.
@MainActor
final class AppIconTests: XCTestCase {
    override class func setUp() {
        TestWorld.enter()
        super.setUp()
    }

    /// The pixel at `x`, `y` (from the top left), 0…1 each.
    private func pixel(_ image: CGImage, _ x: Int, _ y: Int) -> (r: Double, g: Double, b: Double, a: Double) {
        let rep = NSBitmapImageRep(cgImage: image)
        let colour = rep.colorAt(x: x, y: y)?.usingColorSpace(.sRGB) ?? .clear
        return (colour.redComponent, colour.greenComponent, colour.blueComponent, colour.alphaComponent)
    }

    private func luminance(_ p: (r: Double, g: Double, b: Double, a: Double)) -> Double {
        0.2126 * p.r + 0.7152 * p.g + 0.0722 * p.b
    }

    /// How far apart two colours are, 0…1: yellow on blue reads as well as
    /// black on white, though their lightness is close.
    private func apart(_ a: (r: Double, g: Double, b: Double, a: Double), _ b: (r: Double, g: Double, b: Double, a: Double)) -> Double {
        (((a.r - b.r) * (a.r - b.r) + (a.g - b.g) * (a.g - b.g) + (a.b - b.b) * (a.b - b.b)) / 3).squareRoot()
    }

    /// The image as AppKit would draw it at `pixels` square, its bytes.
    private func drawn(_ image: NSImage, _ pixels: Int) -> Data? {
        guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: pixels, pixelsHigh: pixels, bitsPerSample: 8,
                                         samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                                         bytesPerRow: 0, bitsPerPixel: 0) else { return nil }
        rep.size = NSSize(width: pixels, height: pixels)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        image.draw(in: NSRect(x: 0, y: 0, width: pixels, height: pixels))
        NSGraphicsContext.restoreGraphicsState()
        return rep.bitmapData.map { Data(bytes: $0, count: rep.bytesPerRow * pixels) }
    }

    func testTheListIsTheGallerysThirtySevenInItsGroups() {
        XCTAssertEqual(AppIcon.allCases.count, 37)
        XCTAssertEqual(AppIcon.Group.allCases.map { $0.icons.count }, [9, 7, 10, 3, 8])
        XCTAssertEqual(AppIcon.Group.pixel.icons.map(\.name),
                       ["Piksel", "Rutepapir", "Fosfor", "Lommeregner", "Perler", "Kloss", "Korssting", "Kveld"])
        XCTAssertEqual(AppIcon.standard, .papir)
        XCTAssertEqual(AppIcon.tytte.name, "Tyttebær")
        XCTAssertEqual(AppIcon.tytte.gloss, "Lingonberry")
        XCTAssertEqual(Set(AppIcon.allCases.map(\.name)).count, 37)
    }

    /// Each draws at 1024 and at 16, onto an opaque plate with clear
    /// corners round it, and something on the plate that isn't the plate.
    func testEveryIconDrawsAt1024AndAt16() throws {
        for icon in AppIcon.allCases {
            for (pixels, small) in [(1024, false), (16, true), (32, true)] {
                let image = try XCTUnwrap(AppIconArt.image(icon, pixels: pixels, small: small, shadow: false), "\(icon) \(pixels)")
                XCTAssertEqual(image.width, pixels)
                let s = Double(pixels) / 1024
                // A pixel wholly inside the plate's top edge, at 16 too.
                XCTAssertEqual(pixel(image, Int(512 * s), Int(160 * s)).a, 1, accuracy: 0.01, "\(icon) \(pixels): the plate")
                XCTAssertLessThan(pixel(image, 0, 0).a, 0.05, "\(icon) \(pixels): outside the plate")
            }
        }
    }

    /// At 32 points and below the l alone: the column the l stands in
    /// stands apart from the plate either side of it, at 16 points too,
    /// on every icon, the textured and the pixel ones included.
    func testTheSmallOnesAreTheLAndReadAtSixteenPoints() throws {
        XCTAssertTrue(AppIconArt.small(points: 16))
        XCTAssertTrue(AppIconArt.small(points: 32))
        XCTAssertFalse(AppIconArt.small(points: 48))
        XCTAssertFalse(AppIconArt.small(points: 128))
        var report: [String] = []
        for icon in AppIcon.allCases {
            for pixels in [16, 32] {
                let image = try XCTUnwrap(AppIconArt.image(icon, pixels: pixels, small: true, shadow: false))
                // Down the middle, where the l is, against a quarter of the
                // plate in from either side, over the l's height.
                var contrast = 0.0, count = 0.0
                for row in stride(from: pixels * 3 / 8, through: pixels * 5 / 8, by: 1) {
                    let l = pixel(image, pixels / 2, row)
                    contrast += (apart(l, pixel(image, pixels * 9 / 32, row)) + apart(l, pixel(image, pixels * 23 / 32, row))) / 2
                    count += 1
                }
                contrast /= count
                report.append("\(icon.rawValue)@\(pixels): \(String(format: "%.2f", contrast))")
                XCTAssertGreaterThan(contrast, 0.12, "\(icon) at \(pixels) pixels doesn't read as an l")
            }
        }
        print("L CONTRAST " + report.joined(separator: " "))
        // The word's u sits where the l alone leaves plate.
        let word = try XCTUnwrap(AppIconArt.image(.papir, pixels: 256, small: false, shadow: false))
        let l = try XCTUnwrap(AppIconArt.image(.papir, pixels: 256, small: true, shadow: false))
        XCTAssertLessThan(luminance(pixel(word, 128, 128)), 0.3, "the word's u is ink there")
        XCTAssertGreaterThan(luminance(pixel(l, 100, 128)), 0.8, "beside the l is paper")
        XCTAssertLessThan(luminance(pixel(l, 128, 128)), 0.3, "the l is ink")
    }

    /// The Dock's picture has every size, and the l at 16 and 32.
    func testTheDocksPictureHasEverySize() throws {
        let image = AppIconArt.dock(.kanari)
        let sizes = image.representations.map { "\(Int($0.size.width))@\($0.pixelsWide / Int($0.size.width))" }
        XCTAssertEqual(Set(sizes), ["16@1", "16@2", "32@1", "32@2", "128@1", "128@2", "256@1", "256@2", "512@1", "512@2"])
        let sixteen = try XCTUnwrap(image.representations.first { $0.size.width == 16 && $0.pixelsWide == 32 } as? NSBitmapImageRep)
        let l = try XCTUnwrap(AppIconArt.image(.kanari, pixels: 32, small: true))
        XCTAssertEqual(sixteen.cgImage?.dataProvider?.data as Data?, l.dataProvider?.data as Data?)
    }

    /// The sampler: the gallery's grids, and which cells' centres fall in
    /// the stroke. The counts are what a canvas's isPointInStroke gives
    /// for the same grids (AppIconGalleryTests checks them against WebKit).
    func testThePixelSamplerCountsTheGallerysCells() {
        XCTAssertEqual(PixelGrid.cells(small: false).count, 32 * 32)
        XCTAssertEqual(PixelGrid.cells(small: true).count, 19 * 19)
        XCTAssertEqual(PixelGrid.cells(small: false, side: 824 / 26).count, 26 * 26)
        XCTAssertEqual(PixelGrid.cells(small: true, side: 824 / 18).count, 18 * 18)
        XCTAssertEqual(PixelGrid.cells(small: false, side: 824 / 34).count, 34 * 34)
        XCTAssertEqual(PixelGrid.cells(small: true, side: 824 / 22).count, 22 * 22)
        for (small, side) in [(false, nil), (true, nil), (false, 824.0 / 26), (true, 824.0 / 18), (false, 824.0 / 34), (true, 824.0 / 22)] as [(Bool, CGFloat?)] {
            let lit = PixelGrid.lit(small: small, side: side)
            XCTAssertGreaterThan(lit.count, 10)
            // The l alone is one column wide or so, and in the middle.
            if small { XCTAssertTrue(lit.allSatisfy { abs($0.x + $0.side / 2 - 512) < $0.side * 1.6 }, "\(side ?? 0)") }
        }
        XCTAssertEqual(PixelGrid.lit(small: false).count, Self.litWord)
        XCTAssertEqual(PixelGrid.lit(small: true).count, Self.litL)
        // Worked out once for each grid and kept.
        XCTAssertEqual(PixelGrid.cells(small: false), PixelGrid.cells(small: false))
    }

    /// What WebKit's isPointInStroke lit on the gallery's own default
    /// grids (AppIconGalleryTests.testTheSamplerMatchesWebKits).
    static let litWord = 102
    static let litL = 36

    /// Each picture is drawn once: asked for again it is the one kept.
    func testEachPictureIsDrawnOnce() throws {
        let first = try XCTUnwrap(AppIconArt.image(.lyng, pixels: 200, small: false))
        let drawn = AppIconArt.drawn
        let again = try XCTUnwrap(AppIconArt.image(.lyng, pixels: 200, small: false))
        XCTAssertTrue(first === again)
        XCTAssertEqual(AppIconArt.drawn, drawn)
        XCTAssertTrue(AppIconArt.dock(.lyng) === AppIconArt.dock(.lyng))
        XCTAssertNotNil(AppIconArt.kept(.lyng, pixels: 200, small: false))
        XCTAssertNil(AppIconArt.kept(.lyng, pixels: 201, small: false), "kept, not drawn")
    }

    // MARK: - Romfarge

    func testRomfargeFollowsASpacesColours() throws {
        var space = Space(id: UUID(), name: "Work", colour: 0)
        space.colour = 0
        space.gradient = nil
        XCTAssertEqual(AppIconKeeper.wash(for: space), .unset, "no colour: the gallery's own")
        XCTAssertEqual(AppIconKeeper.wash(for: nil), .unset)

        space.colour = 1
        let blue = AppIconKeeper.wash(for: space)
        XCTAssertNotEqual(blue, .unset)
        let lead = try XCTUnwrap(blue.stops.last)
        XCTAssertGreaterThan(lead.b, lead.r, "Blue's colour is blue")
        XCTAssertEqual(blue.angle, SpaceGradient.defaultAngle)

        space.gradient = SpaceGradient(colours: ["#FF6A3D", "#3DA5FF"], angle: 90)
        let gradient = AppIconKeeper.wash(for: space)
        XCTAssertEqual(gradient.angle, 90)
        XCTAssertEqual(gradient.stops.count, 12)
        let (first, last) = (try XCTUnwrap(gradient.stops.first), try XCTUnwrap(gradient.stops.last))
        XCTAssertGreaterThan(first.r, first.b, "from the orange")
        XCTAssertGreaterThan(last.b, last.r, "to the blue")
        // Mixed in OKLab as the wash is: the middle stop is the wash's middle, towards the paper.
        let drawn = try XCTUnwrap(space.gradient?.drawn)
        let middle = OKLab.along(drawn, at: 0.5)
        XCTAssertGreaterThan(middle.chroma, 0.05, "OKLab's middle keeps its colour, where sRGB's goes grey")

        // Drawn again only for colours it hasn't drawn.
        let one = try XCTUnwrap(AppIconArt.image(.romfarge, pixels: 64, small: false, wash: blue))
        let two = try XCTUnwrap(AppIconArt.image(.romfarge, pixels: 64, small: false, wash: gradient))
        XCTAssertFalse(one === two)
        XCTAssertTrue(one === AppIconArt.image(.romfarge, pixels: 64, small: false, wash: blue))
        XCTAssertNotEqual(luminance(pixel(one, 12, 12)), luminance(pixel(two, 12, 12)), accuracy: 0.01)
        // The others take no notice of a space.
        XCTAssertTrue(AppIconArt.image(.fjord, pixels: 64, small: false, wash: blue) === AppIconArt.image(.fjord, pixels: 64, small: false))
    }

    /// The keeper hears the front window's space change colour, and puts
    /// Romfarge in the Dock again in the new one.
    func testRomfargeInTheDockFollowsTheFrontSpace() async throws {
        _ = NSApplication.shared
        let prefs = Shared.prefs
        let was = prefs.appIcon
        defer { prefs.appIcon = was }
        let browser = Browser(record: WindowRecord())
        defer { browser.closeAll() }
        Front.shared.set(browser)
        AppIconKeeper.shared.start(prefs)
        prefs.appIcon = .romfarge
        browser.chooseLook(browser.space.id, .colour(2))
        try await Task.sleep(for: .milliseconds(200))
        await AppIconKeeper.shared.settled()
        let green = AppIconKeeper.shared.wash
        XCTAssertEqual(AppIconKeeper.shared.shown, .init(icon: .romfarge, wash: green))
        XCTAssertTrue(AppIconKeeper.shared.docked === AppIconArt.dock(.romfarge, wash: green))

        browser.chooseLook(browser.space.id, .colour(4))
        try await Task.sleep(for: .milliseconds(200))
        await AppIconKeeper.shared.settled()
        let red = AppIconKeeper.shared.wash
        XCTAssertNotEqual(red, green)
        XCTAssertTrue(AppIconKeeper.shared.docked === AppIconArt.dock(.romfarge, wash: red))
        XCTAssertNotEqual(drawn(AppIconArt.dock(.romfarge, wash: red), 64), drawn(AppIconArt.dock(.romfarge, wash: green), 64))
        XCTAssertEqual(Store.settings.stringArray(forKey: AppIconChoice.washKey), red.stops.map(\.hex), "kept for the Dock tile")
    }

    // MARK: - the choice

    func testTheChoiceIsKeptAndApplied() async throws {
        _ = NSApplication.shared
        let prefs = Shared.prefs
        let was = prefs.appIcon
        defer { prefs.appIcon = was }
        prefs.appIcon = .papir
        AppIconKeeper.shared.start(prefs)
        await AppIconKeeper.shared.settled()
        XCTAssertNil(AppIconKeeper.shared.docked)

        prefs.appIcon = .kanari
        XCTAssertEqual(Store.settings.string(forKey: "app.icon"), "kanari")
        XCTAssertEqual(Preferences().appIcon, .kanari, "read back at the next launch")
        await AppIconKeeper.shared.settled()
        // What was handed to AppKit. Its getter, in a test run, keeps
        // answering with the runner's own icon whatever was set, so what
        // the Dock really shows is checked in the app (see the PR).
        XCTAssertTrue(AppIconKeeper.shared.docked === AppIconArt.dock(.kanari))

        // Papir gives the Dock back the bundled icon.
        prefs.appIcon = .papir
        await AppIconKeeper.shared.settled()
        XCTAssertNil(AppIconKeeper.shared.docked, "nil to AppKit: the system's icon, not a drawing of Papir")
        XCTAssertNotNil(NSApplication.shared.applicationIconImage, "AppKit's own again")
        XCTAssertEqual(AppIconKeeper.shared.shown, .init(icon: .papir, wash: nil))

        Store.settings.set("no such icon", forKey: "app.icon")
        XCTAssertEqual(Preferences().appIcon, .papir, "anything unreadable is Papir")
        Store.settings.set(prefs.appIcon.rawValue, forKey: "app.icon")
    }

    /// What the plug-in reads is what the app wrote.
    func testThePlugInReadsWhatTheAppWrites() {
        let wash = IconWash(stops: [.init(1, 0.5, 0), .init(0, 0.5, 1)], angle: 45)
        let values = AppIconChoice.values(.romfarge, wash)
        let read = AppIconChoice.read(icon: values[AppIconChoice.key], wash: values[AppIconChoice.washKey], angle: values[AppIconChoice.angleKey])
        XCTAssertEqual(read.icon, .romfarge)
        XCTAssertEqual(read.wash?.angle, 45)
        XCTAssertEqual(read.wash?.stops.map(\.hex), ["#FF8000", "#0080FF"])
        XCTAssertEqual(AppIconChoice.read(icon: nil, wash: nil, angle: nil).icon, .papir)
        XCTAssertEqual(AppIconChoice.read(icon: "nordlys", wash: nil, angle: nil).icon, .nordlys)
        XCTAssertNil(AppIconChoice.read(icon: "nordlys", wash: nil, angle: nil).wash)
    }

    // MARK: - Settings

    func testItsRowIsInAppearanceAndFound() {
        let row = SettingsIndex.item("app.icon")
        XCTAssertEqual(row?.page, .appearance)
        XCTAssertEqual(row?.keys, ["app.icon"])
        XCTAssertFalse(row?.findOnly ?? true)
        XCTAssertTrue(SettingsIndex.items(in: "theme").contains { $0.id == "app.icon" })
        XCTAssertTrue(SettingsFile.keys.contains("app.icon"), "carried by the settings file")
        XCTAssertEqual(SettingsPanel.iconsPill(shown: false), "Choose…")
        XCTAssertEqual(SettingsPanel.iconsPill(shown: true), "Done")
    }
}
