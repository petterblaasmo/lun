import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// Screenshots for an agent: made smaller to send, and compared with a
/// saved one pixel by pixel. A pixel has changed when any of its channels
/// moved more than `threshold` of its range (anti-aliasing moves a few), or
/// when only one of the two pictures reaches it.
enum Pictures {
    struct Pixels {
        let width: Int
        let height: Int
        /// RGBA, 8 bits a channel, premultiplied, row by row from the top.
        var bytes: [UInt8]
    }

    struct Difference {
        var changed = 0
        var total = 0
        /// Around every changed pixel, in the pictures' pixels.
        var box: (x: Int, y: Int, width: Int, height: Int)?
        /// The saved picture faded to grey, each changed pixel red.
        var picture: Data?
        var share: Double { total > 0 ? Double(changed) / Double(total) : 0 }
    }

    static let sRGB = CGColorSpace(name: CGColorSpace.sRGB)!

    static func pixels(_ data: Data) -> Pixels? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else { return nil }
        let width = image.width, height = image.height
        guard width > 0, height > 0 else { return nil }
        var bytes = [UInt8](repeating: 0, count: width * height * 4)
        let drawn = bytes.withUnsafeMutableBytes { raw -> Bool in
            guard let context = CGContext(data: raw.baseAddress, width: width, height: height, bitsPerComponent: 8,
                                          bytesPerRow: width * 4, space: sRGB,
                                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
            context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        return drawn ? Pixels(width: width, height: height, bytes: bytes) : nil
    }

    static func compare(_ saved: Pixels, _ now: Pixels, threshold: Double) -> Difference {
        let width = max(saved.width, now.width), height = max(saved.height, now.height)
        let limit = Int((min(max(threshold, 0), 1) * 255).rounded())
        var out = [UInt8](repeating: 255, count: width * height * 4)
        var difference = Difference(total: width * height)
        var left = width, top = height, right = -1, bottom = -1
        for y in 0..<height {
            for x in 0..<width {
                let at = (y * width + x) * 4
                let inSaved = x < saved.width && y < saved.height
                var moved = !(inSaved && x < now.width && y < now.height)
                if !moved {
                    let s = (y * saved.width + x) * 4, n = (y * now.width + x) * 4
                    for channel in 0..<4 where abs(Int(saved.bytes[s + channel]) - Int(now.bytes[n + channel])) > limit {
                        moved = true
                        break
                    }
                }
                if moved {
                    difference.changed += 1
                    left = min(left, x); top = min(top, y); right = max(right, x); bottom = max(bottom, y)
                    out[at] = 230; out[at + 1] = 30; out[at + 2] = 60
                } else if inSaved {
                    let s = (y * saved.width + x) * 4
                    let grey = (Int(saved.bytes[s]) * 3 + Int(saved.bytes[s + 1]) * 6 + Int(saved.bytes[s + 2])) / 10
                    let faded = UInt8(255 - (255 - grey) / 4)
                    out[at] = faded; out[at + 1] = faded; out[at + 2] = faded
                }
            }
        }
        if right >= 0 {
            difference.box = (left, top, right - left + 1, bottom - top + 1)
            difference.picture = png(Pixels(width: width, height: height, bytes: out))
        }
        return difference
    }

    static func png(_ pixels: Pixels) -> Data? {
        guard let provider = CGDataProvider(data: Data(pixels.bytes) as CFData),
              let image = CGImage(width: pixels.width, height: pixels.height, bitsPerComponent: 8, bitsPerPixel: 32,
                                  bytesPerRow: pixels.width * 4, space: sRGB,
                                  bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
                                  provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent)
        else { return nil }
        return png(image)
    }

    static func png(_ image: CGImage) -> Data? {
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(destination, image, nil)
        return CGImageDestinationFinalize(destination) ? data as Data : nil
    }

    /// The picture to send an agent to look at: its longer side at most
    /// `edge` pixels, as a JPEG, or as it came when that can't be made.
    static func light(_ data: Data, edge: Int) -> (data: Data, kind: String) {
        let small = smaller(data, edge: edge)
        let out = NSMutableData()
        guard let source = CGImageSourceCreateWithData(small as CFData, nil), let image = CGImageSourceCreateImageAtIndex(source, 0, nil),
              let destination = CGImageDestinationCreateWithData(out, UTType.jpeg.identifier as CFString, 1, nil) else { return (small, "image/png") }
        CGImageDestinationAddImage(destination, image, [kCGImageDestinationLossyCompressionQuality: 0.82] as CFDictionary)
        return CGImageDestinationFinalize(destination) ? (out as Data, "image/jpeg") : (small, "image/png")
    }

    /// The picture with its longer side at most `edge` pixels; as it is
    /// when it is no longer.
    static func smaller(_ data: Data, edge: Int) -> Data {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = properties[kCGImagePropertyPixelWidth] as? Int,
              let height = properties[kCGImagePropertyPixelHeight] as? Int,
              max(width, height) > edge else { return data }
        let options: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true,
                                        kCGImageSourceThumbnailMaxPixelSize: edge,
                                        kCGImageSourceCreateThumbnailWithTransform: true]
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary), let out = png(image) else { return data }
        return out
    }
}
