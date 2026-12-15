import AppKit
import WebKit
let args = CommandLine.arguments
let born = NSSize(width: Double(args[1])!, height: Double(args[2])!)
let wait = Double(args[3])!, after = Double(args[4])!
let pages = Int(ProcessInfo.processInfo.environment["PAGES"] ?? "3")!
setvbuf(stdout, nil, _IONBF, 0)
@MainActor func span(_ web: WKWebView) async throws -> String {
    let image = try await web.takeSnapshot(configuration: WKSnapshotConfiguration())
    let rep = NSBitmapImageRep(data: image.tiffRepresentation!)!
    try? rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: "shot-\(pages)-\(Int(born.width))-\(wait).png"))
    var low = Int.max, high = -1
    for y in stride(from: 0, to: rep.pixelsHigh, by: 6) { for x in stride(from: 0, to: rep.pixelsWide, by: 3) {
        if let c = rep.colorAt(x: x, y: y), c.brightnessComponent < 0.2 { low = min(low, x); high = max(high, x) } } }
    return high < low ? "none of \(rep.pixelsWide)" : String(format: "%.3f (%d-%d of %d)", Double(high-low)/Double(rep.pixelsWide), low, high, rep.pixelsWide)
}
@MainActor func run() async throws {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("probe-\(UUID().uuidString).pdf")
    var box = CGRect(x: 0, y: 0, width: 720, height: 405)
    let c = CGContext(url as CFURL, mediaBox: &box, nil)!
    for _ in 0..<pages { c.beginPDFPage(nil); c.setFillColor(NSColor.black.cgColor); c.fill(box); c.endPDFPage() }
    c.closePDF()
    let size = NSSize(width: 1000, height: 700)
    let window = NSWindow(contentRect: NSRect(x: -6000, y: -6000, width: 1000, height: 700), styleMask: [.borderless], backing: .buffered, defer: false)
    let web = WKWebView(frame: NSRect(origin: .zero, size: born), configuration: WKWebViewConfiguration())
    if let f = ProcessInfo.processInfo.environment["DSF"].flatMap(Double.init) {
        let sel = NSSelectorFromString("_setOverrideDeviceScaleFactor:")
        typealias F = @convention(c) (AnyObject, Selector, CGFloat) -> Void
        unsafeBitCast(web.method(for: sel), to: F.self)(web, sel, CGFloat(f)); print("dsf \(f)", terminator: " ")
    }
    web.loadFileURL(url, allowingReadAccessTo: url.deletingLastPathComponent())
    try await Task.sleep(nanoseconds: UInt64(wait * 1e9))
    window.contentView?.addSubview(web)
    web.frame = NSRect(origin: .zero, size: size)
    try await Task.sleep(nanoseconds: UInt64(after * 1e9))
    print("pages \(pages) born \(Int(born.width))x\(Int(born.height)) wait \(wait) after \(after) scale \(window.backingScaleFactor) scroller \(NSScroller.preferredScrollerStyle.rawValue) loading \(web.isLoading):", try await span(web))
    try? FileManager.default.removeItem(at: url)
    exit(0)
}
let app = NSApplication.shared
app.appearance = NSAppearance(named: .aqua); app.setActivationPolicy(.prohibited)
Task { @MainActor in try await run() }
app.run()
