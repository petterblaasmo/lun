import AppKit
import XCTest
@testable import Search

/// Frame in Capture… (CaptureFrame.swift): what it is framed on, how much
/// room it has, and that the picture inside is the one that was taken.
@MainActor
final class CaptureFrameTests: XCTestCase {
    private let red = NSColor(srgbRed: 0.9, green: 0.1, blue: 0.1, alpha: 1)

    private func picture(_ size: CGSize, scale: CGFloat = 2, _ colour: NSColor) -> NSImage {
        let context = CGContext(data: nil, width: Int(size.width * scale), height: Int(size.height * scale),
                                bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.setFillColor(colour.cgColor)
        context.fill(CGRect(x: 0, y: 0, width: context.width, height: context.height))
        return NSImage(cgImage: context.makeImage()!, size: size)
    }

    /// A pixel's own values, sRGB in both the picture taken and the framed
    /// one. `colorAt` calls them Generic RGB whatever the picture is in, and
    /// converted from that the picture taken read 0.93 for its own 0.9.
    private func pixel(_ image: NSImage, _ x: Int, _ y: Int) throws -> NSColor {
        let cg = try XCTUnwrap(image.cgImage(forProposedRect: nil, context: nil, hints: nil))
        XCTAssertEqual(cg.colorSpace?.name, CGColorSpace.sRGB)
        let read = try XCTUnwrap(NSBitmapImageRep(cgImage: cg).colorAt(x: x, y: y))
        return NSColor(srgbRed: read.redComponent, green: read.greenComponent, blue: read.blueComponent, alpha: read.alphaComponent)
    }

    func testTheSpacesColourComesBeforeTheSites() {
        let icon = picture(CGSize(width: 32, height: 32), red)
        let violet = CaptureFrame.wash(space: .colour(5), icon: icon, dark: false)
        XCTAssertEqual(violet, CaptureFrame.wash(space: .colour(5), icon: nil, dark: false))
        let site = CaptureFrame.wash(space: nil, icon: icon, dark: false)
        XCTAssertNotEqual(site, CaptureFrame.wash(space: nil, icon: nil, dark: false))
        XCTAssertGreaterThan(site.colours[1].a, 0.1, "a red icon's wash is red")
    }

    func testAGradientKeepsItsColoursAndItsWay() {
        let gradient = SpaceGradient(colours: ["#3DAF6E", "#4285F4", "#9E66E6"], angle: 90)
        let wash = CaptureFrame.wash(space: .gradient(gradient), icon: nil, dark: false)
        XCTAssertEqual(wash.colours.count, 3)
        XCTAssertEqual(wash.angle, 90)
        XCTAssertTrue(wash.css.hasPrefix("linear-gradient(90deg, #"), wash.css)
    }

    func testNeitherIsAQuietGrey() {
        let black = picture(CGSize(width: 32, height: 32), .black)
        for dark in [false, true] {
            let wash = CaptureFrame.wash(space: nil, icon: black, dark: dark)
            XCTAssertEqual(wash, CaptureFrame.wash(space: nil, icon: nil, dark: dark))
            XCTAssertTrue(wash.colours.allSatisfy { $0.chroma < 0.03 })
        }
    }

    func testThePictureIsThereAsItWasTaken() throws {
        let taken = picture(CGSize(width: 300, height: 200), red)
        let wash = CaptureFrame.wash(space: .colour(1), icon: nil, dark: false)
        let framed = try XCTUnwrap(CaptureFrame.framed(taken, on: wash, dark: false))
        let margin = CaptureFrame.margin(taken.size)
        XCTAssertEqual(framed.size, CGSize(width: 300 + margin * 2, height: 200 + margin * 2))
        let cg = try XCTUnwrap(framed.cgImage(forProposedRect: nil, context: nil, hints: nil))
        XCTAssertEqual(cg.width, Int(framed.size.width * 2), "as sharp as it was")
        // Its middle is the picture, its own corner and the frame's the wash.
        let middle = try pixel(framed, cg.width / 2, cg.height / 2)
        XCTAssertEqual(middle.redComponent, 0.9, accuracy: 0.02)
        XCTAssertEqual(middle.blueComponent, 0.1, accuracy: 0.02)
        for (x, y) in [(2, 2), (cg.width - 3, cg.height - 3), (Int(margin * 2) + 1, Int(margin * 2) + 1)] {
            let ground = try pixel(framed, x, y)
            XCTAssertGreaterThan(ground.blueComponent, ground.redComponent, "blue at \(x), \(y)")
        }
    }

    func testRoomAndCornersFitWhatWasTaken() {
        XCTAssertEqual(CaptureFrame.margin(CGSize(width: 40, height: 20)), 36)
        XCTAssertEqual(CaptureFrame.margin(CGSize(width: 1280, height: 800)), 90)
        XCTAssertEqual(CaptureFrame.margin(CGSize(width: 1200, height: 20_000)), 96)
        XCTAssertEqual(CaptureFrame.corner(CGSize(width: 1280, height: 800)), Radius.float)
        XCTAssertEqual(CaptureFrame.corner(CGSize(width: 90, height: 24)), 6)
    }

    func testTheLayerSaysWhetherFrameWasLit() {
        XCTAssertEqual(SnapGeometry.Choice(["kind": "area", "framed": true])?.framed, true)
        XCTAssertEqual(SnapGeometry.Choice(["kind": "area"])?.framed, false)
    }
}
