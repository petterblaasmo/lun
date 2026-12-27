import AppKit
import SwiftUI
import WebKit

// Before and after: what a coding agent changed on the site you build, on
// the page itself. As your message goes to the agent (its hook's look,
// AgentControl.peeked) or it is given your notes (AgentNotes), the page you
// look at on a dev server is pictured. Once it looks different there, the
// line under it has Compare: the picture from before over the page as it is
// now, with a divider to pull between them.
//
// Now is the page, live, not a picture of it; before is only what was in
// sight, at the place it was scrolled to, so comparing goes back there.
// Pictures are kept in memory, one a tab, for as long as the tab is open or
// until your next message, and go nowhere.

@MainActor
final class BeforeAfter: ObservableObject {
    static let shared = BeforeAfter()

    struct Before {
        let image: NSImage
        /// The picture small, to tell whether the page looks different.
        fileprivate let small: [UInt8]
        let page: String
        let size: CGSize
        let zoom: CGFloat
        let scroll: CGPoint
        let at: Date
    }

    @Published private(set) var before: [Tab.ID: Before] = [:]
    /// Those that look different now.
    @Published private(set) var changed: Set<Tab.ID> = []
    @Published private(set) var comparing: Tab.ID?
    /// Where the divider is, across the page.
    @Published var split: CGFloat = 0.5

    private var tabs: [Tab.ID: Held] = [:]
    private var watching: Task<Void, Never>?

    private final class Held {
        weak var tab: Tab?
        /// How much the page had changed as it was last looked at.
        var seen = -1
        var busy = false
        init(_ tab: Tab) { self.tab = tab }
    }

    /// The most pages pictured at once: the ones you went between.
    private static let most = 4

    // MARK: - before

    /// Your message has gone: the dev page you are looking at, as it is.
    func sent() {
        guard let tab = AgentControl.window(in: Browsers.all, front: Browsers.front)?.active else { return }
        keep(tab)
    }

    /// The page pictured, in the place of any picture from before.
    func keep(_ tab: Tab) {
        guard AgentRules.isDevTab(tab), !tab.shy, !tab.asleep, !tab.loading, comparing != tab.id,
              let web = tab.built, web.window != nil else { return }
        Task {
            guard let page = await place(web), let image = await picture(web) else { return }
            guard let small = Self.small(image) else { return }
            // Scrolled while it was pictured: neither one place nor the other.
            guard let still = await place(web), still.scroll == page.scroll, still.url == page.url else { return }
            before[tab.id] = Before(image: image, small: small, page: page.url, size: web.bounds.size,
                                    zoom: AgentMarks.scale(tab), scroll: page.scroll, at: Date())
            changed.remove(tab.id)
            let held = Held(tab)
            held.seen = still.changes
            tabs[tab.id] = held
            if before.count > Self.most, let oldest = before.min(by: { $0.value.at < $1.value.at })?.key { forget(oldest) }
            watch()
        }
    }

    func forget(_ id: Tab.ID) {
        if comparing == id { comparing = nil }
        before[id] = nil
        tabs[id] = nil
        changed.remove(id)
    }

    // MARK: - after

    /// Whether there is something to compare on the page as it is now.
    func can(_ tab: Tab) -> Bool { changed.contains(tab.id) && fits(tab) }

    /// The same page, as wide and as near as it was pictured.
    private func fits(_ tab: Tab) -> Bool {
        guard let before = before[tab.id], let web = tab.built, !tab.asleep else { return false }
        return abs(web.bounds.width - before.size.width) < 1 && abs(web.bounds.height - before.size.height) < 60
            && abs(AgentMarks.scale(tab) - before.zoom) < 0.001 && AgentNotes.page(tab.pageAddress?.absoluteString) == before.page
    }

    func toggle(_ tab: Tab) {
        if comparing == tab.id { return done() }
        guard can(tab), let before = before[tab.id], let web = tab.built else { return NSSound.beep() }
        AgentNotes.shared.done()
        Task {
            _ = await Self.run(web, "scrollTo({ left: \(Double(before.scroll.x)), top: \(Double(before.scroll.y)), behavior: 'instant' }); true")
            split = 0.5
            comparing = tab.id
        }
    }

    func done() { comparing = nil }

    /// Looked for while there is a picture to compare with: a page that has
    /// changed since, and come to rest, is pictured again and told apart.
    private func watch() {
        guard watching == nil else { return }
        watching = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(700))
                guard let self else { return }
                for (id, held) in tabs where held.tab == nil { forget(id) }
                guard !tabs.isEmpty else {
                    watching = nil
                    return
                }
                for held in tabs.values { await look(held) }
            }
        }
    }

    private func look(_ held: Held) async {
        guard !held.busy, let tab = held.tab, comparing != tab.id, !tab.loading, !tab.asleep, let web = tab.built, web.window != nil,
              let before = before[tab.id] else { return }
        held.busy = true
        defer { held.busy = false }
        guard let page = await place(web), page.changes != held.seen, page.quiet >= 0.4 else { return }
        guard page.url == before.page, fits(tab) else { return }
        // Scrolled away: what was in sight then can't be told from here. It
        // is looked at once you are back, and offered until then.
        guard page.scroll == before.scroll else {
            if !changed.contains(tab.id) { changed.insert(tab.id) }
            return
        }
        guard let image = await picture(web), let small = Self.small(image), self.before[tab.id]?.at == before.at else { return }
        held.seen = page.changes
        let differs = Self.differ(before.small, small)
        if differs != changed.contains(tab.id) {
            if differs { changed.insert(tab.id) } else { changed.remove(tab.id) }
        }
    }

    // MARK: - the page's side

    private struct Place {
        let url: String
        let scroll: CGPoint
        /// Counts up as the page changes; another number for another document.
        let changes: Int
        let quiet: Double
    }

    private func place(_ web: WKWebView) async -> Place? {
        guard let said = await Self.run(web, Self.script) as? [String: Any], let url = said["url"] as? String,
              let x = said["x"] as? Double, let y = said["y"] as? Double else { return nil }
        return Place(url: AgentNotes.page(url), scroll: CGPoint(x: x, y: y), changes: said["changes"] as? Int ?? 0, quiet: said["quiet"] as? Double ?? 0)
    }

    private static let script = #"""
    (function () {
      var w = globalThis.__lunBefore;
      if (!w) {
        w = globalThis.__lunBefore = { n: Math.floor(Math.random() * 1e9) + 1, at: performance.now() };
        var moved = function () { w.n++; w.at = performance.now(); };
        new MutationObserver(moved).observe(document, { subtree: true, childList: true, attributes: true, characterData: true });
        // A stylesheet or a picture drawn anew once it has come.
        document.addEventListener('load', moved, true);
      }
      return { url: location.href, x: Math.round(scrollX), y: Math.round(scrollY), changes: w.n, quiet: (performance.now() - w.at) / 1000 };
    })()
    """#

    private static func run(_ web: WKWebView, _ script: String) async -> Any? {
        await withCheckedContinuation { (done: CheckedContinuation<Any?, Never>) in
            web.evaluateJavaScript(script, in: nil, in: Web.world) { done.resume(returning: try? $0.get()) }
        }
    }

    private func picture(_ web: WKWebView) async -> NSImage? {
        let configuration = WKSnapshotConfiguration()
        configuration.afterScreenUpdates = false
        return try? await web.takeSnapshot(configuration: configuration)
    }

    // MARK: - telling them apart

    private static let smallWidth = 360

    /// The picture drawn small, its colours in a row.
    static func small(_ image: NSImage) -> [UInt8]? {
        guard let cg = image.cgImage(forProposedRect: nil, context: nil, hints: nil), cg.width > 0 else { return nil }
        let height = max(1, cg.height * smallWidth / cg.width)
        var bytes = [UInt8](repeating: 0, count: smallWidth * height * 4)
        let drawn = bytes.withUnsafeMutableBytes { buffer -> Bool in
            guard let context = CGContext(data: buffer.baseAddress, width: smallWidth, height: height, bitsPerComponent: 8, bytesPerRow: smallWidth * 4,
                                          space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
            context.interpolationQuality = .medium
            context.draw(cg, in: CGRect(x: 0, y: 0, width: smallWidth, height: height))
            return true
        }
        return drawn ? bytes : nil
    }

    /// Whether you could tell them apart: a few of the small picture's dots
    /// clearly another colour. A caret that blinks is not a change.
    static func differ(_ a: [UInt8], _ b: [UInt8]) -> Bool {
        guard a.count == b.count else { return true }
        var dots = 0, at = 0
        while at < a.count {
            if abs(Int(a[at]) - Int(b[at])) > 20 || abs(Int(a[at + 1]) - Int(b[at + 1])) > 20 || abs(Int(a[at + 2]) - Int(b[at + 2])) > 20 {
                dots += 1
                if dots > 12 { return true }
            }
            at += 4
        }
        return false
    }

    /// For the bench.
    var state: [String: Any] {
        ["kept": before.count, "changed": changed.count, "comparing": comparing != nil, "split": Double(split)]
    }
}

/// Before over the page as it is now, on the stage where the page is.
struct BeforeAfterLayer: View {
    @ObservedObject var tab: Tab
    let page: CGRect
    /// The page's corners, which the picture over it has too.
    let corner: CGFloat
    @ObservedObject private var shared = BeforeAfter.shared

    var body: some View {
        ZStack(alignment: .topLeading) {
            if shared.comparing == tab.id, let before = shared.before[tab.id] {
                BeforeAfterView(before: before, page: page.size, split: shared.split, move: { shared.split = $0 }, done: { shared.done() })
                    .transition(.opacity)
            }
        }
        .frame(width: page.width, height: page.height, alignment: .topLeading)
        .clipShape(RoundedRectangle(cornerRadius: corner, style: .continuous))
        .offset(x: page.minX, y: page.minY)
        .animation(Motion.quick, value: shared.comparing)
    }
}

private struct BeforeAfterView: View {
    let before: BeforeAfter.Before
    let page: CGSize
    let split: CGFloat
    let move: (CGFloat) -> Void
    let done: () -> Void

    var body: some View {
        let x = (page.width * split).rounded()
        ZStack(alignment: .topLeading) {
            // The page under it is neither pressed nor scrolled meanwhile.
            BeforeAfterSurface(move: { move(min(1, max(0, $0 / max(page.width, 1)))) },
                               step: { move(min(1, max(0, split + $0))) }, done: done)
            Image(nsImage: before.image)
                .resizable()
                .frame(width: before.size.width, height: before.size.height)
                .frame(width: x, height: page.height, alignment: .topLeading)
                .clipped()
                .allowsHitTesting(false)
            // White with a hairline down each side: seen on a page of any
            // colour, where a shadow would tint what is being compared.
            Rectangle()
                .fill(.white)
                .frame(width: 2, height: page.height)
                .padding(.horizontal, 0.5)
                .background(.black.opacity(0.35))
                .offset(x: x - 1.5)
                .allowsHitTesting(false)
            // Which side is which, on the divider's own handle.
            HStack(spacing: 8) {
                Text("Before").frame(width: Self.word, alignment: .trailing)
                HStack(spacing: 5) {
                    Image(systemName: "chevron.left")
                    Image(systemName: "chevron.right")
                }
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(Palette.muted)
                Text("After").frame(width: Self.word, alignment: .leading)
            }
            .font(.system(size: 12, weight: .medium))
            .foregroundStyle(Palette.ink)
            .frame(width: Self.handle, height: 28)
            .elevated(.lift, in: Capsule())
            .offset(x: x - Self.handle / 2, y: page.height / 2 - 14)
            .allowsHitTesting(false)
            HStack(spacing: 14) {
                HStack(spacing: 9) {
                    Text("Before and after").fontWeight(.medium).foregroundStyle(Palette.ink)
                    if page.width >= 560 {
                        Text("Since your message at \(before.at.formatted(date: .omitted, time: .shortened))").foregroundStyle(Palette.muted)
                    }
                }
                .font(.system(size: 13))
                Pill("Done", filled: true, large: true, action: done)
            }
            .lineLimit(1)
            .padding(.leading, 16)
            .padding(.trailing, 8)
            .padding(.vertical, 8)
            .fixedSize()
            .elevated(.float, in: Capsule())
            .padding(.bottom, 16)
            .frame(width: page.width, height: page.height, alignment: .bottom)
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Before and after")
        .accessibilityAdjustableAction { move(min(1, max(0, split + ($0 == .increment ? 0.1 : -0.1)))) }
    }

    private static let word: CGFloat = 40
    private static let handle: CGFloat = 132
}

/// The hand on the divider: a press anywhere brings it there, and it goes
/// along; the arrows move it, and Escape is done.
private struct BeforeAfterSurface: NSViewRepresentable {
    let move: (CGFloat) -> Void
    let step: (CGFloat) -> Void
    let done: () -> Void

    func makeNSView(context: Context) -> Surface { Surface() }
    func updateNSView(_ view: Surface, context: Context) { view.hand = self }

    final class Surface: NSView {
        var hand: BeforeAfterSurface?

        override var isFlipped: Bool { true }
        override var acceptsFirstResponder: Bool { true }
        override var mouseDownCanMoveWindow: Bool { false }
        override func resetCursorRects() { addCursorRect(bounds, cursor: .resizeLeftRight) }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            DispatchQueue.main.async { [weak self] in if let self { self.window?.makeFirstResponder(self) } }
        }

        override func mouseDown(with event: NSEvent) { hand?.move(convert(event.locationInWindow, from: nil).x) }
        override func mouseDragged(with event: NSEvent) { hand?.move(convert(event.locationInWindow, from: nil).x) }
        override func scrollWheel(with event: NSEvent) {}

        override func keyDown(with event: NSEvent) {
            switch event.keyCode {
            case 123: hand?.step(-0.05)
            case 124: hand?.step(0.05)
            case 53, 36: hand?.done()
            default: super.keyDown(with: event)
            }
        }
    }
}

/// In the line under a dev page, once it looks different from how it did as
/// your message went.
struct BeforeAfterChip: View {
    let tab: Tab
    @ObservedObject private var shared = BeforeAfter.shared

    var body: some View {
        if shared.can(tab) {
            let on = shared.comparing == tab.id
            Button { shared.toggle(tab) } label: {
                HStack(spacing: 5) {
                    Image(systemName: "rectangle.split.2x1").font(.system(size: 11, weight: .medium))
                    Text("Compare")
                }
            }
            .buttonStyle(FootChip(on: on))
            .help("See the page as it was before your last message, beside how it is now")
            .accessibilityAddTraits(on ? .isSelected : [])
        }
    }
}
