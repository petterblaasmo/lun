import AppKit
import LunIcon
import SwiftUI
import WebKit
import XCTest
@testable import Search

/// The icons against their source: Icon/alternates/gallery.html drawn by
/// WebKit beside Lun's own drawing of each, and the picker as Settings
/// shows it. In borderless windows far off every screen. LUN_PICTURES
/// keeps the pictures: the side-by-side sheets at 128 and 16 points, the
/// picker light and dark, and the Dock preview in both looks.
@MainActor
final class AppIconGalleryTests: XCTestCase {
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

    private static let gallery = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        .deletingLastPathComponent().appendingPathComponent("Icon/alternates/gallery.html")

    private func window(_ size: NSSize, dark: Bool = false) -> NSWindow {
        let window = NSWindow(contentRect: NSRect(origin: NSPoint(x: -20_000, y: -20_000), size: size),
                              styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        window.orderFrontRegardless()
        windows.append(window)
        return window
    }

    private func keep(_ image: CGImage?, _ name: String) {
        guard let folder = ProcessInfo.processInfo.environment["LUN_PICTURES"], let image,
              let png = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]) else { return }
        try? png.write(to: URL(fileURLWithPath: folder).appendingPathComponent(name + ".png"))
    }

    // MARK: - WebKit's drawing of the gallery

    private final class Loaded: NSObject, WKNavigationDelegate {
        var done: CheckedContinuation<Void, Never>?
        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) { done?.resume(); done = nil }
    }

    private func load(_ view: WKWebView, _ go: (WKWebView) -> Void) async {
        let loaded = Loaded()
        view.navigationDelegate = loaded
        await withCheckedContinuation { (done: CheckedContinuation<Void, Never>) in
            loaded.done = done
            go(view)
        }
        view.navigationDelegate = nil
    }

    /// Every icon's SVG as the gallery writes it, the word and the l, its
    /// animation stopped on the first space.
    private func gallerySVGs(in view: WKWebView) async throws -> [String: [String]] {
        await load(view) { $0.loadFileURL(Self.gallery, allowingReadAccessTo: Self.gallery.deletingLastPathComponent()) }
        let script = """
        const out = {};
        for (const card of document.querySelectorAll('.card')) {
          const id = card.dataset.id;
          document.getElementById('pick-' + id).click();
          const svgs = [...document.querySelectorAll('#p-sizes svg')].map(s => s.outerHTML.replace(/<animate[^>]*\\/>/g, ''));
          out[id] = [svgs[0], svgs[3]];
        }
        return JSON.stringify(out);
        """
        let answer = try await view.callAsyncJavaScript(script, contentWorld: .page)
        let json = try XCTUnwrap(answer as? String)
        return try XCTUnwrap(JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: [String]])
    }

    private static let across = 8
    private static let cell: CGFloat = 140

    /// The SVGs laid out on a page of their own, `size` points each, and
    /// WebKit's picture of it, cut back into one image per icon.
    private func drawn(_ svgs: [String], size: CGFloat, in view: WKWebView) async throws -> [CGImage] {
        let rows = (svgs.count + Self.across - 1) / Self.across
        let page = CGSize(width: CGFloat(Self.across) * Self.cell, height: CGFloat(rows) * Self.cell)
        view.setFrameSize(page)
        let body = svgs.enumerated().map { index, svg in
            let x = CGFloat(index % Self.across) * Self.cell, y = CGFloat(index / Self.across) * Self.cell
            let sized = svg.replacingOccurrences(of: "<svg ", with: "<svg width=\"\(Int(size))\" height=\"\(Int(size))\" ")
            return "<div style=\"position:absolute;left:\(Int(x))px;top:\(Int(y))px\">\(sized)</div>"
        }.joined()
        await load(view) { $0.loadHTMLString("<html><body style=\"margin:0;background:transparent\">\(body)</body></html>", baseURL: nil) }
        try await Task.sleep(for: .milliseconds(300))
        let config = WKSnapshotConfiguration()
        config.rect = CGRect(origin: .zero, size: page)
        let snapshot = try await view.takeSnapshot(configuration: config)
        let whole = try XCTUnwrap(snapshot.cgImage(forProposedRect: nil, context: nil, hints: nil))
        let ratio = CGFloat(whole.width) / page.width
        return try svgs.indices.map { index in
            let rect = CGRect(x: CGFloat(index % Self.across) * Self.cell * ratio, y: CGFloat(index / Self.across) * Self.cell * ratio,
                              width: size * ratio, height: size * ratio).integral
            return try XCTUnwrap(whole.cropping(to: rect))
        }
    }

    /// The same image at `pixels`, its bytes, premultiplied RGBA.
    private func bytes(_ image: CGImage, _ pixels: Int) -> [UInt8] {
        var out = [UInt8](repeating: 0, count: pixels * pixels * 4)
        out.withUnsafeMutableBytes { raw in
            let ctx = CGContext(data: raw.baseAddress, width: pixels, height: pixels, bitsPerComponent: 8, bytesPerRow: pixels * 4,
                                space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
            ctx.interpolationQuality = .high
            ctx.draw(image, in: CGRect(x: 0, y: 0, width: pixels, height: pixels))
        }
        return out
    }

    /// How far apart two pictures are, 0 to 1: the mean difference of
    /// their colours over the plate, each over white.
    private func distance(_ a: CGImage, _ b: CGImage, pixels: Int = 128) -> Double {
        let one = bytes(a, pixels), two = bytes(b, pixels)
        var sum = 0.0, count = 0.0
        for index in stride(from: 0, to: one.count, by: 4) {
            for channel in 0..<3 {
                let x = Double(one[index + channel]) + 255 - Double(one[index + 3])
                let y = Double(two[index + channel]) + 255 - Double(two[index + 3])
                sum += abs(x - y) / 255
                count += 1
            }
        }
        return sum / count
    }

    /// A sheet of pairs, the gallery's on the left and Lun's on the right,
    /// each with its name under it.
    private func sheet(_ pairs: [(String, CGImage, CGImage)], side: CGFloat, zoom: CGFloat = 1, dark: Bool = false) -> CGImage? {
        let shown = side * zoom, gap: CGFloat = 12, label: CGFloat = 20
        let cellW = shown * 2 + gap * 3, cellH = shown + label + gap * 2
        let across = 6
        let rows = (pairs.count + across - 1) / across
        let width = Int(CGFloat(across) * cellW), height = Int(CGFloat(rows) * cellH)
        guard let ctx = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { return nil }
        ctx.setFillColor(dark ? CGColor(gray: 0.12, alpha: 1) : CGColor(gray: 0.96, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
        ctx.interpolationQuality = zoom > 1 ? .none : .high
        for (index, (name, gallery, lun)) in pairs.enumerated() {
            let x = CGFloat(index % across) * cellW, top = CGFloat(index / across) * cellH
            let y = CGFloat(height) - top - gap - shown
            ctx.draw(gallery, in: CGRect(x: x + gap, y: y, width: shown, height: shown))
            ctx.draw(lun, in: CGRect(x: x + gap * 2 + shown, y: y, width: shown, height: shown))
            let font = CTFontCreateWithName("Helvetica" as CFString, 12, nil)
            let text = CFAttributedStringCreate(nil, "\(name): gallery · Lun" as CFString,
                                                [kCTFontAttributeName: font, kCTForegroundColorAttributeName: CGColor(gray: dark ? 0.85 : 0.2, alpha: 1)] as CFDictionary)!
            ctx.textPosition = CGPoint(x: x + gap, y: y - 16)
            CTLineDraw(CTLineCreateWithAttributedString(text), ctx)
        }
        return ctx.makeImage()
    }

    /// Lun's drawing of each icon beside WebKit's of the gallery's SVG, at
    /// 128 points and, the l alone, at 16. Each pair close; the pictures
    /// show how close.
    func testEachIconMatchesTheGallerysDrawing() async throws {
        let view = WKWebView(frame: NSRect(x: 0, y: 0, width: 1120, height: 700))
        window(NSSize(width: 1120, height: 700)).contentView = view
        let svgs = try await gallerySVGs(in: view)
        XCTAssertEqual(Set(svgs.keys), Set(AppIcon.allCases.map(\.rawValue)), "the gallery's ids are the icons'")

        let icons = AppIcon.allCases
        let large = try await drawn(icons.map { svgs[$0.rawValue]?[0] ?? "" }, size: 128, in: view)
        let small = try await drawn(icons.map { svgs[$0.rawValue]?[1] ?? "" }, size: 16, in: view)
        var report: [String] = []
        var pairs: [(String, CGImage, CGImage)] = [], tiny: [(String, CGImage, CGImage)] = []
        for (index, icon) in icons.enumerated() {
            let pixels = large[index].width
            let lun = try XCTUnwrap(AppIconArt.image(icon, pixels: pixels, small: false, shadow: false))
            let d = distance(large[index], lun)
            report.append("\(icon.rawValue) \(String(format: "%.3f", d))")
            // Romfarge in the gallery is its first space; here it is the
            // same colours, as nothing has chosen a space.
            XCTAssertLessThan(d, 0.06, "\(icon) is not the gallery's")
            pairs.append((icon.name, large[index], lun))
            let l = try XCTUnwrap(AppIconArt.image(icon, pixels: small[index].width, small: true, shadow: false))
            let ld = distance(small[index], l, pixels: small[index].width)
            report.append("\(icon.rawValue)@16 \(String(format: "%.3f", ld))")
            XCTAssertLessThan(ld, 0.1, "\(icon) at 16 is not the gallery's")
            tiny.append((icon.name, small[index], l))
        }
        print("GALLERY DISTANCE " + report.joined(separator: ", "))
        keep(sheet(pairs, side: CGFloat(large[0].width)), "icons-128-gallery-vs-lun")
        keep(sheet(tiny, side: CGFloat(small[0].width), zoom: 4), "icons-16-gallery-vs-lun")
        keep(sheet(tiny, side: CGFloat(small[0].width), zoom: 4, dark: true), "icons-16-gallery-vs-lun-dark")
    }

    /// The sampler against a canvas: the gallery's own pixel grids, and
    /// WebKit's isPointInStroke on the gallery's own path.
    func testTheSamplerMatchesWebKits() async throws {
        let view = WKWebView(frame: NSRect(x: 0, y: 0, width: 400, height: 400))
        window(NSSize(width: 400, height: 400)).contentView = view
        let svgs = try await gallerySVGs(in: view)
        let papir = try XCTUnwrap(svgs["papir"])
        let script = """
        function lit(svg, cell) {
          const doc = new DOMParser().parseFromString(svg, 'image/svg+xml');
          const path = doc.querySelector('path');
          const ctx = document.createElement('canvas').getContext('2d');
          ctx.lineWidth = +path.getAttribute('stroke-width'); ctx.lineCap = 'round'; ctx.lineJoin = 'round';
          const p = new Path2D(path.getAttribute('d'));
          let n = 0;
          for (let y = 100 + cell / 2; y < 924; y += cell)
            for (let x = 100 + cell / 2; x < 924; x += cell) if (ctx.isPointInStroke(p, x, y)) n++;
          return n;
        }
        return [lit(word, 25.75), lit(l, 44), lit(word, 824 / 26), lit(l, 824 / 18), lit(word, 824 / 34), lit(l, 824 / 22)];
        """
        let answer = try await view.callAsyncJavaScript(script, arguments: ["word": papir[0], "l": papir[1]], contentWorld: .page)
        let counts = try XCTUnwrap(answer as? [Int])
        let ours = [PixelGrid.lit(small: false).count, PixelGrid.lit(small: true).count,
                    PixelGrid.lit(small: false, side: 824 / 26).count, PixelGrid.lit(small: true, side: 824 / 18).count,
                    PixelGrid.lit(small: false, side: 824 / 34).count, PixelGrid.lit(small: true, side: 824 / 22).count]
        print("SAMPLER webkit=\(counts) lun=\(ours)")
        XCTAssertEqual(ours, counts)
        XCTAssertEqual(counts.first, AppIconTests.litWord)
        XCTAssertEqual(counts[1], AppIconTests.litL)
    }

    // MARK: - the picker

    private func picture(_ view: some View, size: NSSize, dark: Bool, name: String) async throws -> NSBitmapImageRep {
        let window = window(size, dark: dark)
        let host = NSHostingView(rootView: view.frame(width: size.width).background(Palette.ground))
        window.contentView = host
        // The icons are drawn off the main thread, then shown.
        try await waitToLookRight(.milliseconds(2500), keptIn: "LUN_PICTURES")
        host.layoutSubtreeIfNeeded()
        let rep = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
        host.cacheDisplay(in: host.bounds, to: rep)
        XCTAssertEqual(CGFloat(rep.pixelsWide), size.width * window.backingScaleFactor)
        keep(rep.cgImage, "\(name)-\(dark ? "dark" : "light")")
        return rep
    }

    func testThePickerLightAndDark() async throws {
        _ = NSApplication.shared
        let prefs = Shared.prefs
        let was = prefs.appIcon
        defer { prefs.appIcon = was }
        prefs.appIcon = .nordlys
        for dark in [false, true] {
            let picker = AppIconPicker(prefs: prefs).padding(24)
            let rep = try await picture(picker, size: NSSize(width: 600, height: 1640), dark: dark, name: "app-icon-picker")
            XCTAssertGreaterThan(rep.pixelsHigh, 0)
        }
    }

    func testTheDockPreviewInBothLooks() async throws {
        for icon in [AppIcon.nordlys, .papir, .piksel] {
            for dark in [false, true] {
                let preview = AppIconPreview(icon: icon, wash: .unset).padding(24)
                _ = try await picture(preview, size: NSSize(width: 600, height: 620), dark: dark, name: "app-icon-preview-\(icon.rawValue)")
            }
        }
    }

    /// All 37 at 16 points, pixel for pixel, at 1x and at 2x: each pixel
    /// drawn as a square eight (1x) or four (2x) wide, so the sheet shows
    /// what a 16-point icon really has to work with.
    func testAllAtSixteenPointsPixelForPixel() throws {
        let icons = AppIcon.allCases, across = 10, zoom = 8, cell = 16 * zoom, gap = 12
        let rows = (icons.count + across - 1) / across
        for dark in [false, true] {
            let width = across * (cell * 2 + gap * 3), height = rows * (cell + gap * 2)
            let ctx = try XCTUnwrap(CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                              space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                              bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
            ctx.setFillColor(dark ? CGColor(gray: 0.12, alpha: 1) : CGColor(gray: 0.96, alpha: 1))
            ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
            ctx.interpolationQuality = .none
            for (index, icon) in icons.enumerated() {
                let x = (index % across) * (cell * 2 + gap * 3), y = height - (index / across + 1) * (cell + gap * 2) + gap
                for (scale, offset) in [(1, gap), (2, gap * 2 + cell)] {
                    let image = try XCTUnwrap(AppIconArt.image(icon, pixels: 16 * scale, small: true))
                    XCTAssertEqual(image.width, 16 * scale)
                    ctx.draw(image, in: CGRect(x: x + offset, y: y, width: cell, height: cell))
                }
            }
            keep(ctx.makeImage(), "app-icons-16pt-pixels-\(dark ? "dark" : "light")")
        }
    }

    /// All 37 at 16 points as the Dock and ⌘Tab get them, on light and dark.
    func testAllAtSixteenPoints() async throws {
        for dark in [false, true] {
            let grid = VStack(alignment: .leading, spacing: 10) {
                ForEach(AppIcon.Group.allCases) { group in
                    HStack(spacing: 10) {
                        ForEach(group.icons) { icon in AppIconPicture(icon: icon, points: 16) }
                    }
                }
            }.padding(16)
            _ = try await picture(grid, size: NSSize(width: 300, height: 160), dark: dark, name: "app-icons-16pt")
        }
    }
}
