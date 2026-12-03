import AppKit
import CoreGraphics

/// The icons as pictures: drawn once for each icon, size and space colour,
/// and kept. Nothing here draws again unless asked for a picture it hasn't
/// got, so an icon standing in the Dock costs nothing while it stands.
public enum AppIconArt {
    private struct Key: Hashable {
        let icon: AppIcon
        let pixels: Int
        let small: Bool
        let wash: IconWash?
        let shadow: Bool
    }

    private static var pictures: [Key: CGImage] = [:]
    private static var docked: [Key: NSImage] = [:]
    private static let lock = NSLock()
    /// Romfarge makes a new picture for each space it is shown in; past
    /// this many pictures the oldest colours aren't worth keeping.
    private static let most = 600

    /// How many pictures have been drawn, for the tests to see none is
    /// drawn twice.
    public private(set) static var drawn = 0

    /// Where the l alone takes over from the word, as in the bundled icon.
    public static func small(points: CGFloat) -> Bool { points <= 32 }

    /// The icon `pixels` square: the word, or the l alone when `small`.
    /// With `shadow`, the soft shadow under the plate that Icon/icon.swift
    /// gives the bundled one, so the two sit alike in the Dock.
    public static func image(_ icon: AppIcon, pixels: Int, small: Bool, wash: IconWash? = nil, shadow: Bool = true) -> CGImage? {
        let key = Key(icon: icon, pixels: pixels, small: small, wash: icon.live ? wash : nil, shadow: shadow)
        lock.lock()
        if let image = pictures[key] { lock.unlock(); return image }
        lock.unlock()
        guard let image = draw(icon, pixels: pixels, small: small, wash: key.wash, shadow: shadow) else { return nil }
        lock.lock()
        defer { lock.unlock() }
        if pictures.count >= most { pictures.removeAll(keepingCapacity: true) }
        pictures[key] = image
        drawn += 1
        return image
    }

    /// The picture if it has been drawn already, and nothing otherwise:
    /// for a view's first frame, which mustn't wait on a drawing.
    public static func kept(_ icon: AppIcon, pixels: Int, small: Bool, wash: IconWash? = nil, shadow: Bool = true) -> CGImage? {
        let key = Key(icon: icon, pixels: pixels, small: small, wash: icon.live ? wash : nil, shadow: shadow)
        lock.lock()
        defer { lock.unlock() }
        return pictures[key]
    }

    private static func draw(_ icon: AppIcon, pixels: Int, small: Bool, wash: IconWash?, shadow: Bool) -> CGImage? {
        guard let sheet = Sketch(pixels: pixels, small: small) else { return nil }
        icon.draw(on: sheet, wash: wash)
        guard shadow else { return sheet.image() }
        guard let out = Sketch(pixels: pixels, small: small) else { return nil }
        let s = CGFloat(pixels) / 1024
        out.ctx.setShadow(offset: CGSize(width: 0, height: -10 * s), blur: 24 * s, color: CGColor(gray: 0, alpha: 0.18))
        out.put(sheet.image())
        return out.image()
    }

    /// The icon as the Dock and ⌘Tab take it: every size they ask for, the
    /// l alone at 32 points and below, at 1x and 2x.
    public static func dock(_ icon: AppIcon, wash: IconWash? = nil) -> NSImage {
        let key = Key(icon: icon, pixels: 0, small: false, wash: icon.live ? wash : nil, shadow: true)
        lock.lock()
        if let image = docked[key] { lock.unlock(); return image }
        lock.unlock()
        let image = NSImage(size: NSSize(width: 512, height: 512))
        for points in [16, 32, 128, 256, 512] {
            for scale in [1, 2] {
                guard let picture = Self.image(icon, pixels: points * scale, small: small(points: CGFloat(points)), wash: key.wash) else { continue }
                let rep = NSBitmapImageRep(cgImage: picture)
                rep.size = NSSize(width: points, height: points)
                image.addRepresentation(rep)
            }
        }
        lock.lock()
        defer { lock.unlock() }
        if docked.count >= 40 { docked.removeAll(keepingCapacity: true) }
        docked[key] = image
        return image
    }
}
