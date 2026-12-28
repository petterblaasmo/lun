import AppKit
import WebKit

// Two fingers tapped twice: the block under them fills the width, the way
// Safari's smart zoom does; tapped again, the page is back at its own size
// with the same spot still under the fingers. The page picks the block: it
// is the only one that knows where a column ends.
//
// WebKit can be given the new size only in one step, and that lost the line
// being read. So the page makes its jump under a picture of the wider of the
// two views, which Core Animation moves from the one to the other: the page
// is laid out once, and the line under the fingers stays there throughout.
// On the way out the page as it was, pixel for pixel, lies on that picture
// and goes with it, so the first frame is the page itself both ways.

@MainActor
final class SmartZoom {
    private weak var page: PageView?
    private var move: Task<Void, Never>?
    /// What lies over the page while it moves, read by the tests.
    private(set) var cover: CALayer?
    private var limit: DispatchWorkItem?

    /// A page that has stopped answering is never left under its picture.
    static let patience: TimeInterval = 0.6

    init(_ page: PageView) {
        self.page = page
    }

    /// Two fingers, tapped twice at a point of the view.
    func tap(at point: CGPoint) {
        stop()
        page?.glider.stop()
        move = Task { [weak self] in
            await self?.zoom(at: point)
            if !Task.isCancelled { self?.stop() }
        }
    }

    /// A new gesture, a key, a press or another page: the move is over, and
    /// the page is there as it is.
    func stop() {
        guard move != nil else { return }
        move?.cancel()
        move = nil
        limit?.cancel()
        cover?.removeFromSuperlayer()
        cover = nil
    }

    private func zoom(at point: CGPoint) async {
        guard let page else { return }
        let size = page.bounds.size, scale = page.magnification, whole = page.pageZoom
        let ask = PageView.smart(x: point.x / whole, y: point.y / whole, scale: scale, width: size.width / whole)
        guard let text = try? await page.evaluateJavaScript(ask, contentWorld: Web.world) as? String,
              let target = try? JSONDecoder().decode(Target.self, from: Data(text.utf8)), !Task.isCancelled else { return }

        // Nothing should move, or a PDF, which WebKit scales in a way of its
        // own and says nothing of where: the page is simply there.
        let before = Motion.smartZoom > 0 && !page.showsPDF ? await picture(of: page, afterUpdates: false) : nil
        guard !Task.isCancelled, page.allowsMagnification, page.bounds.size == size,
              page.magnification == scale, page.pageZoom == whole else { return }
        if let before { lay(before, over: page) }
        page.setMagnification(target.scale, centeredAt: point)
        // Read back, since the page can stop short at an edge.
        let scroll = "window.scrollTo({ left: \(target.x), top: \(target.y), behavior: 'instant' }); [visualViewport.pageLeft, visualViewport.pageTop]"
        guard let at = try? await page.evaluateJavaScript(scroll, contentWorld: Web.world) as? [Double], at.count == 2,
              !Task.isCancelled, let before, let cover else { return }

        let inward = target.scale > scale
        let wide = inward ? before : await picture(of: page, afterUpdates: true)
        guard !Task.isCancelled, cover === self.cover, let wide, page.bounds.size == size else { return }
        // The closer view's place in the wider one, in points of the wider.
        let ratio = min(scale, target.scale) / max(scale, target.scale)
        let unit = (inward ? scale : -target.scale) * whole
        let close = CGRect(x: (at[0] - target.ox) * unit, y: (at[1] - target.oy) * unit,
                           width: size.width * ratio, height: size.height * ratio)
        let there = Task { await page.presented() }
        play(from: inward ? nil : close, to: inward ? close : nil, wide: wide, close: inward ? nil : before, in: cover)
        try? await Task.sleep(for: .seconds(Motion.smartZoom))
        // The page is under it by now, or it is waited for. A fade, as the
        // picture going in is the page grown, and the page is sharp.
        await there.value
        guard !Task.isCancelled, let fade = Motion.leftover(1, of: "opacity", .reveal) else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        cover.opacity = 0
        cover.add(fade, forKey: "gone")
        CATransaction.commit()
        try? await Task.sleep(for: .seconds(fade.duration))
    }

    /// The picture over the page exactly where the page is, cut to it: the
    /// card's round corners and what the bars cover are the stage's to cut,
    /// and it cuts the page's layers with this one among them.
    private func lay(_ picture: CGImage, over page: PageView) {
        guard let layer = page.layer else { return }
        let cover = CALayer(), sheet = CALayer()
        cover.frame = layer.bounds
        cover.masksToBounds = true
        cover.zPosition = 1
        // Counted from the top, as the page is.
        cover.isGeometryFlipped = !layer.contentsAreFlipped()
        sheet.anchorPoint = .zero
        sheet.bounds = CGRect(origin: .zero, size: layer.bounds.size)
        sheet.contents = picture
        cover.addSublayer(sheet)
        layer.addSublayer(cover)
        self.cover = cover
        giveUp(in: Self.patience)
    }

    /// From one place in the wide view to another, nil being all of it.
    private func play(from: CGRect?, to: CGRect?, wide: CGImage, close: CGImage?, in cover: CALayer) {
        guard let sheet = cover.sublayers?.first else { return }
        func filled(_ part: CGRect?) -> CATransform3D {
            guard let part, part.width > 0 else { return CATransform3DIdentity }
            let scale = cover.bounds.width / part.width
            return CATransform3DTranslate(CATransform3DMakeScale(scale, scale, 1), -part.minX, -part.minY, 0)
        }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        sheet.contents = wide
        sheet.transform = filled(to)
        sheet.add(Motion.smartZoomed("transform", from: NSValue(caTransform3D: filled(from)), to: NSValue(caTransform3D: filled(to))),
                  forKey: "smartZoom")
        if let close, let from {
            let sharp = CALayer()
            sharp.frame = from
            sharp.contents = close
            sharp.opacity = 0
            sheet.addSublayer(sharp)
            sharp.add(Motion.smartZoomed("opacity", from: NSNumber(value: 1), to: NSNumber(value: 0)), forKey: "smartZoom")
        }
        CATransaction.commit()
        giveUp(in: Motion.smartZoom + Self.patience)
    }

    private func giveUp(in time: TimeInterval) {
        limit?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.stop() }
        limit = work
        DispatchQueue.main.asyncAfter(deadline: .now() + time, execute: work)
    }

    private func picture(of page: PageView, afterUpdates: Bool) async -> CGImage? {
        let shot = WKSnapshotConfiguration()
        shot.afterScreenUpdates = afterUpdates
        return try? await page.takeSnapshot(configuration: shot).cgImage(forProposedRect: nil, context: nil, hints: nil)
    }

    private struct Target: Decodable {
        /// Where the page was, and where it is to be, at which scale.
        var ox: CGFloat, oy: CGFloat, scale: CGFloat, x: CGFloat, y: CGFloat
    }
}

private extension PageView {
    /// Once what the page has been told so far is on screen, or a second on.
    func presented() async {
        await withCheckedContinuation { done in afterNextPresentation { done.resume() } }
    }
}
