import AppKit
import Metal
import QuartzCore

/// A window's layers put together as the window server puts them, for the
/// bench and the tests. `CALayer.render(in:)` leaves out what only the
/// compositor does: it rounds all four corners whatever `maskedCorners`
/// says, so a picture made with it can't tell a square corner from a round
/// one, nor a page's corners from its row's (#1701).
enum LayerPicture {
    /// A whole window: its frame's layers one at a time and laid over each
    /// other here, since the frame drawn as one comes out empty. `behind`
    /// stands in for the desktop, for a window of glass: nothing is behind a
    /// window kept off every screen, and its blur came out one flat shade.
    /// Laid under `content` alone, the layer the glass is in: the window's
    /// own frame is drawn below it, and would have hidden the picture.
    @MainActor
    static func window(_ frame: CALayer, scale: CGFloat, behind: CGImage? = nil, under content: CALayer? = nil) -> CGImage? {
        let size = frame.bounds.size
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let over = CGContext(data: nil, width: Int(size.width * scale), height: Int(size.height * scale), bitsPerComponent: 8,
                                   bytesPerRow: 0, space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        over.scaleBy(x: scale, y: scale)
        for layer in frame.sublayers ?? [] where !layer.isHidden {
            if let picture = composited(layer, scale: scale, behind: layer === content ? behind : nil) { over.draw(picture, in: layer.frame) }
        }
        return over.makeImage()
    }

    @MainActor
    static func composited(_ layer: CALayer, scale: CGFloat, behind: CGImage? = nil) -> CGImage? {
        guard let device = MTLCreateSystemDefaultDevice(), let queue = device.makeCommandQueue(),
              let space = CGColorSpace(name: CGColorSpace.sRGB) else { return nil }
        let size = layer.bounds.size
        let (width, height) = (Int(size.width * scale), Int(size.height * scale))
        guard width > 0, height > 0 else { return nil }
        let wanted = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: width, height: height, mipmapped: false)
        wanted.usage = [.renderTarget, .shaderRead]
        wanted.storageMode = device.hasUnifiedMemory ? .shared : .managed
        guard let texture = device.makeTexture(descriptor: wanted) else { return nil }

        // Drawn from a root of the picture's own size, which grows the layer
        // to its scale, and put back where it was in its window after.
        let renderer = CARenderer(mtlTexture: texture, options: [kCARendererColorSpace: space, kCARendererMetalCommandQueue: queue])
        let root = CALayer()
        root.anchorPoint = .zero
        root.bounds = CGRect(x: 0, y: 0, width: width, height: height)
        root.sublayerTransform = CATransform3DMakeScale(scale, scale, 1)
        let (home, was) = (layer.superlayer, layer.position)
        let place = home?.sublayers?.firstIndex { $0 === layer }
        func moved(_ move: () -> Void) {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            move()
            CATransaction.commit()
            CATransaction.flush()
        }
        moved {
            if let behind {
                let desktop = CALayer()
                desktop.contents = behind
                desktop.frame = CGRect(origin: .zero, size: size)
                root.addSublayer(desktop)
            }
            root.addSublayer(layer)
            layer.position = CGPoint(x: size.width * layer.anchorPoint.x, y: size.height * layer.anchorPoint.y)
            renderer.layer = root
            renderer.bounds = root.bounds
        }
        renderer.beginFrame(atTime: CACurrentMediaTime(), timeStamp: nil)
        renderer.addUpdate(renderer.bounds)
        renderer.render()
        renderer.endFrame()
        moved {
            renderer.layer = nil
            layer.removeFromSuperlayer()
            layer.position = was
            if let home { home.insertSublayer(layer, at: UInt32(place ?? 0)) }
        }

        guard let done = queue.makeCommandBuffer() else { return nil }
        if texture.storageMode == .managed, let copy = done.makeBlitCommandEncoder() {
            copy.synchronize(resource: texture)
            copy.endEncoding()
        }
        done.commit()
        done.waitUntilCompleted()

        // Handed over from the foot up, as Core Animation counts.
        let row = width * 4
        var foot = [UInt8](repeating: 0, count: row * height)
        texture.getBytes(&foot, bytesPerRow: row, from: MTLRegionMake2D(0, 0, width, height), mipmapLevel: 0)
        var top = [UInt8]()
        top.reserveCapacity(foot.count)
        for y in stride(from: height - 1, through: 0, by: -1) { top += foot[y * row..<(y + 1) * row] }
        guard let data = CGDataProvider(data: Data(top) as CFData) else { return nil }
        return CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: row, space: space,
                       bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue),
                       provider: data, decode: nil, shouldInterpolate: false, intent: .defaultIntent)
    }
}
