import SwiftUI

/// The address dragged out of its line (#1529): the page's link, for a
/// field, another app or the tabs, and a .webloc named after the page,
/// which is what the Finder keeps in a folder.
enum AddressDragOut {
    static let webloc = "com.apple.web-internet-location"

    /// Nil for what another app can't open (Lun's own pages, a file, an
    /// empty tab). Never a password in the address (Keep.address).
    static func provider(for url: URL?, named title: String) -> NSItemProvider? {
        guard let address = Keep.address(of: url), let link = URL(string: address) else { return nil }
        let provider = NSItemProvider(object: link as NSURL)
        // SwiftUI hands a named provider's types to the Finder as promised
        // files, and the Finder takes those over the link, so the promise
        // is the .webloc itself.
        provider.suggestedName = fileName(title)
        provider.registerFileRepresentation(forTypeIdentifier: webloc, fileOptions: [], visibility: .all) { done in
            let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".webloc")
            do {
                try PropertyListSerialization.data(fromPropertyList: ["URL": address], format: .binary, options: 0).write(to: file)
                // Copied by the time this returns.
                done(file, false, nil)
                try? FileManager.default.removeItem(at: file)
            } catch {
                done(nil, false, error)
            }
            return nil
        }
        return provider
    }

    /// The page's title as a file's name, without its ".webloc": a colon is
    /// a dash, as in Safari's own, marks that don't show are shown, as in a
    /// download's name (DownloadNames), and it is cut where a file's name can't
    /// go on (255 bytes) and where the promise cuts it (200 characters),
    /// the ending included; past either the name is lost for a generic one.
    static func fileName(_ title: String) -> String {
        var name = DownloadNames.visible(title.split(whereSeparator: \.isNewline).joined(separator: " "))
            .replacingOccurrences(of: ":", with: "-")
        while name.utf16.count > 193 || name.utf8.count > 248 { name.removeLast() }
        return name
    }

    /// The page's own title, not a name given to its tab.
    @MainActor static func provider(for tab: Tab) -> NSItemProvider? {
        guard tab.page == nil else { return nil }
        return provider(for: tab.address, named: tab.title.isEmpty ? tab.label : tab.title)
    }
}

extension View {
    /// Carried off, what it is on takes `tab`'s address along. A click on
    /// it is still the line's.
    @ViewBuilder func dragsAddress(of tab: Tab, when on: Bool) -> some View {
        if on, tab.page == nil, Keep.address(of: tab.address) != nil {
            onDrag { AddressDragOut.provider(for: tab) ?? NSItemProvider() }
        } else {
            self
        }
    }

    /// In the column, which opens a link let go of over it: the page's own
    /// address let go of on its own line, as a click that slipped does,
    /// opens nothing. Any other link goes to the tabs as before.
    @ViewBuilder func keepsOwnAddress(of tab: Tab, in browser: Browser, when on: Bool) -> some View {
        if on {
            onDrop(of: [.url, .text], isTargeted: nil) { browser.take($0, unless: Keep.address(of: tab.address)) }
        } else {
            self
        }
    }
}
