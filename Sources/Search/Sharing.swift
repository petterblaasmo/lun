import AppKit

// File › Share…: the page, wherever the Mac would send it — Mail, Messages,
// AirDrop, Notes, anything else registered. Safari has a button for this on
// its toolbar; this app has no toolbar, so it lives in the File menu instead,
// and as Share… in a tab's right-click menu and the address's (#349). There
// SwiftUI's ShareLink gives AppKit's standard share item, which opens the
// same picker. A submenu of the services would be built from
// NSSharingService.sharingServices(forItems:), which macOS 13 deprecated in
// favour of that item.

extension Tab {
    /// What Share sends: the address of a page on the web. A file's
    /// address would send the file itself, and Lun's own pages and a
    /// data: or blob: address mean nothing on another device.
    var shareLink: URL? {
        guard let url = address, let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https" else {
            return nil
        }
        return url
    }
}

extension Browser {
    /// With no button to open under, the picker opens from the top right
    /// corner of the page, about where Safari keeps its Share button: just
    /// under the row when the tabs are across the top, and beside the
    /// column's page otherwise. The window's own corner is the fallback.
    /// A small window with the keys shares its own page, from its own
    /// corner (see filed).
    func share(in key: NSWindow? = NSApp.keyWindow) {
        let tab = filed(in: key)
        let little = LittleWindow.owning(key) == nil ? nil : key
        guard let url = tab?.shareLink, let window = little ?? self.window ?? Links.window,
              let view = tab?.built.flatMap({ $0.window === window ? $0 : nil }) ?? window.contentView
        else { return }
        // A few points in from the corner, so the arrow points at the page
        // rather than at its edge. Flipped or not, the picker hangs below.
        let inset: CGFloat = 12
        let y = view.isFlipped ? inset : view.bounds.maxY - inset
        let anchor = NSRect(x: view.bounds.maxX - inset, y: y, width: 1, height: 1)
        NSSharingServicePicker(items: [url]).show(relativeTo: anchor, of: view, preferredEdge: view.isFlipped ? .maxY : .minY)
    }
}
