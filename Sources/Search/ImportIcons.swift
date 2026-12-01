import AppKit
import SwiftUI

// Each browser to bring things over from, under its own app's icon: on the
// Welcome's bring-over page and on Bring Things Over. The app is found by
// its bundle id first, so one renamed or installed somewhere of its own
// still shows, then by its usual file name in /Applications or
// ~/Applications. A browser whose data is here and whose app isn't wears its
// first letter on a grey tile, the shape of an app icon: no other company's
// logo is kept in Lun.

extension ImportSource {
    /// What a browser is shown by: its app's icon, or its letter.
    enum Icon {
        case app(NSImage)
        case letter(String)
    }

    /// The app's bundle identifiers, the usual one first.
    var bundleIDs: [String] {
        switch self {
        case .chromium(let s): return s.bundleIDs
        case .mozilla(let s): return s.bundleIDs
        case .webkit(let s): return s.bundleIDs
        }
    }

    /// The app's file names, looked for when no bundle id finds it.
    var appNames: [String] {
        switch self {
        case .chromium(let s): return s.app.isEmpty ? [] : [s.app]
        case .mozilla(let s): return s.apps.isEmpty ? ["\(s.name).app", "\(s.name) Browser.app"] : s.apps
        case .webkit(let s): return s.apps.isEmpty ? ["\(s.name).app"] : s.apps
        }
    }

    /// Where the app is on this Mac, if it is.
    var appURL: URL? {
        for id in bundleIDs {
            if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id) { return url }
        }
        let folders = [URL(fileURLWithPath: "/Applications"),
                       FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Applications")]
        for folder in folders {
            for name in appNames {
                let url = folder.appendingPathComponent(name)
                if FileManager.default.fileExists(atPath: url.path) { return url }
            }
        }
        return nil
    }

    /// The other browser's own icon, where its app is on this Mac. Looked
    /// up once per browser: a row is drawn again on every hover.
    var appIcon: NSImage? {
        ImportIconCache.icon(for: id) { appURL.map { NSWorkspace.shared.icon(forFile: $0.path) } }
    }

    /// Its icon, or else its first letter.
    var icon: Icon {
        if let appIcon { return .app(appIcon) }
        return .letter(String(name.prefix(1)).uppercased())
    }
}

/// The icons found, and the ones not, by source: finding an app asks Launch
/// Services, and drawing an icon file is not free either.
enum ImportIconCache {
    private static let lock = NSLock()
    nonisolated(unsafe) private static var found: [String: NSImage?] = [:]

    static func icon(for id: String, find: () -> NSImage?) -> NSImage? {
        lock.lock()
        if let known = found[id] { lock.unlock(); return known }
        lock.unlock()
        let icon = find()
        lock.lock()
        found[id] = icon
        lock.unlock()
        return icon
    }
}

/// A browser's icon at an app icon's size: the app's own, or its letter on
/// a grey tile drawn where an app icon's own tile is.
struct BrowserIcon: View {
    let icon: ImportSource.Icon
    let size: CGFloat

    var body: some View {
        switch icon {
        case .app(let image):
            Image(nsImage: image)
                .resizable()
                .interpolation(.high)
                .frame(width: size, height: size)
        case .letter(let letter):
            // A macOS app icon's tile is 824 of its 1024 points, rounded by
            // about 185 of them: the letter's tile is the same.
            let tile = size * 824 / 1024
            Text(letter)
                .font(.system(size: tile * 0.48, weight: .medium))
                .foregroundStyle(Palette.muted)
                .frame(width: tile, height: tile)
                .background(Palette.fillHover, in: RoundedRectangle(cornerRadius: tile * 0.225, style: .continuous))
                .frame(width: size, height: size)
        }
    }
}
