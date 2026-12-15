import AppKit
import UniformTypeIdentifiers
setvbuf(stdout, nil, _IOLBF, 0)
_ = NSApplication.shared
func time(_ what: String, _ body: () -> Void) {
    let began = Date(); body()
    print(String(format: "%7.2f s  %@", Date().timeIntervalSince(began), what))
}
func draw(_ image: NSImage, _ side: Int) {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: side, pixelsHigh: side, bitsPerSample: 8, samplesPerPixel: 4,
                               hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    image.draw(in: NSRect(x: 0, y: 0, width: side, height: side))
    NSGraphicsContext.restoreGraphicsState()
}
let ws = NSWorkspace.shared
for (name, type) in [("pdf", UTType.pdf), ("zip", .zip), ("png", .png), ("pdf again", .pdf)] {
    var image = NSImage()
    time("\(name): ask") { image = ws.icon(for: type) }
    time("\(name): draw at 32") { draw(image, 32) }
    time("\(name): draw at 64") { draw(image, 64) }
}
var safari = NSImage()
time("Safari: ask") { safari = ws.icon(forFile: "/Applications/Safari.app") }
time("Safari: draw at 64") { draw(safari, 64) }
