import AppKit
import SwiftUI
import XCTest
@testable import Search

/// What wore the Mac's accent colour in Lun's own chrome wears the space's
/// colour now (Palette.accent): the loading line, the drop lines and the
/// ring round a field with the keys. Drawn in a borderless window far off
/// every screen; LUN_PICTURES keeps the pictures. Names are made up.
@MainActor
final class AccentDrawnTests: XCTestCase {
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

    private func srgb(_ color: Color, dark: Bool) -> [CGFloat] {
        var parts: [CGFloat] = []
        NSAppearance(named: dark ? .darkAqua : .aqua)!.performAsCurrentDrawingAppearance {
            let ns = NSColor(color).usingColorSpace(.sRGB)!
            parts = [ns.redComponent, ns.greenComponent, ns.blueComponent]
        }
        return parts
    }

    func testTheLoadingLineWearsTheSpacesColour() throws {
        let view = LoadingLine.LineView(frame: NSRect(x: 0, y: 0, width: 200, height: 2))
        let line = try XCTUnwrap(view.layer?.sublayers?.first)
        let green = Spaces.colours[2]
        view.tint = green
        let drawn = try XCTUnwrap(line.backgroundColor.flatMap { NSColor(cgColor: $0)?.usingColorSpace(.sRGB) })
        let wanted = srgb(green, dark: false)
        XCTAssertEqual(drawn.redComponent, wanted[0], accuracy: 0.01)
        XCTAssertEqual(drawn.greenComponent, wanted[1], accuracy: 0.01)
        XCTAssertEqual(drawn.blueComponent, wanted[2], accuracy: 0.01)
        view.tint = nil
        let ink = try XCTUnwrap(line.backgroundColor.flatMap { NSColor(cgColor: $0)?.usingColorSpace(.sRGB) })
        XCTAssertLessThan(abs(ink.redComponent - ink.blueComponent), 0.02, "No colour: grey ink, not blue")
    }

    /// The column with a pin being carried between two rows, a field with
    /// the keys and a page loading: in a space of a colour, and in one
    /// with none.
    private struct Scene: View {
        let tint: Color?

        var body: some View {
            VStack(alignment: .leading, spacing: 14) {
                ZStack(alignment: .leading) {
                    Rectangle().fill(Palette.hairline).frame(height: Metrics.loadingLine)
                    Rectangle().fill(Palette.accent(tint)).frame(width: 150, height: Metrics.loadingLine)
                }
                VStack(alignment: .leading, spacing: 2) {
                    row("Atlas notes")
                    row("Fjord tickets")
                        .overlay(alignment: .top) { PinFolderMark().offset(y: -2) }
                    row("Kart drafts")
                }
                Text("kart.example/routes")
                    .font(.system(size: 13))
                    .foregroundStyle(Palette.ink)
                    .padding(.horizontal, 12)
                    .frame(maxWidth: .infinity, minHeight: 32, alignment: .leading)
                    .elevated(.float, in: RoundedRectangle(cornerRadius: Radius.card, style: .continuous))
                    .overlay {
                        RoundedRectangle(cornerRadius: Radius.card + 3, style: .continuous)
                            .strokeBorder(Palette.accent(tint), lineWidth: 2)
                            .padding(-3)
                    }
            }
            .padding(20)
            .frame(width: 260)
            .background(Palette.frame)
            .environment(\.spaceTint, tint)
        }

        private func row(_ title: String) -> some View {
            HStack(spacing: 8) {
                RoundedRectangle(cornerRadius: 4, style: .continuous).fill(Palette.faint).frame(width: 16, height: 16)
                Text(title).font(.system(size: 13)).foregroundStyle(Palette.ink)
            }
            .padding(.horizontal, 10)
            .frame(maxWidth: .infinity, minHeight: 32, alignment: .leading)
        }
    }

    func testDrawnLightAndDark() async throws {
        _ = NSApplication.shared
        for dark in [false, true] {
            for (name, tint) in [("green", Optional(Spaces.colours[2])), ("none", nil)] {
                let host = NSHostingView(rootView: Scene(tint: tint))
                let window = NSWindow(contentRect: NSRect(x: -20_000, y: -20_000, width: 260, height: 220),
                                      styleMask: .borderless, backing: .buffered, defer: false)
                window.isReleasedWhenClosed = false
                window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
                window.contentView = host
                window.setContentSize(host.fittingSize)
                window.orderFrontRegardless()
                windows.append(window)
                try await Task.sleep(for: .milliseconds(300))
                host.layoutSubtreeIfNeeded()
                let rep = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
                host.cacheDisplay(in: host.bounds, to: rep)
                // The loading line's start, 20 points in and 21 down: the
                // space's colour, or grey ink.
                let scale = CGFloat(rep.pixelsWide) / rep.size.width
                let line = try XCTUnwrap(rep.colorAt(x: Int(30 * scale), y: Int(21 * scale))?.usingColorSpace(.sRGB))
                if tint == nil {
                    XCTAssertLessThan(abs(line.redComponent - line.blueComponent), 0.05, "\(name) \(dark): grey")
                } else {
                    XCTAssertGreaterThan(line.greenComponent, line.blueComponent + 0.1, "\(name) \(dark): the space's green")
                }
                if let folder = ProcessInfo.processInfo.environment["LUN_PICTURES"],
                   let png = rep.representation(using: .png, properties: [:]) {
                    try png.write(to: URL(fileURLWithPath: folder).appendingPathComponent("accent-\(name)-\(dark ? "dark" : "light").png"))
                }
            }
        }
    }
}
